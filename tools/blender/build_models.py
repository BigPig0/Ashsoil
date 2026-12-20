"""Ashsoil 模型生成管线（Blender 4.5 无头模式）

用法：
  blender -b --factory-startup -P tools/blender/build_models.py -- \
      --names zombie_normal,deer,axe_stone --out <输出目录>

风格目标：
  平滑着色的有机低模（blob 组合 + 细分曲面），不再使用方块拼装；
  允许较高面数（不设 2000 三角面上限），按观感与运行帧率控制。

坐标约定（与游戏既有 GLB 一致，勿改）：
  Blender 创作空间：+Z 向上，+Y 朝前（角色正面），+X 朝右
  导出 glTF 后由 Blender 自动转换：+Y 向上，-Z 朝前 —— 与 Godot 的 -Z 前向一致
  单位模型原点在脚底中心；物品模型原点在底部中心
  动画枢轴节点名必须保持：arm_left/arm_right/leg_left/leg_right（人形）、
  leg_0..leg_7（四足/蜘蛛）、wing_left/wing_right（鸟/蝙蝠）——由 ExternalModelRig 识别
"""

import argparse
import math
import os
import random
import sys

import bmesh
import bpy
from mathutils import Vector, Matrix, Quaternion, noise

# ---------------------------------------------------------------- 基础工具


def reset_scene() -> None:
	bpy.ops.wm.read_factory_settings(use_empty=True)
	_TEX_CACHE.clear()


# 顶点色通道：贴图方案下关闭（避免 COLOR_0 与贴图重复相乘）
USE_VERTEX_COLORS = False
_TEX_CACHE = {}


def make_material(name, color, roughness=0.92, metallic=0.0, emission=None, emission_strength=1.0):
	m = bpy.data.materials.new(name)
	m.use_nodes = True
	bsdf = m.node_tree.nodes.get("Principled BSDF")
	bsdf.inputs["Base Color"].default_value = (color[0], color[1], color[2], 1.0)
	bsdf.inputs["Roughness"].default_value = roughness
	bsdf.inputs["Metallic"].default_value = metallic
	if emission is not None:
		bsdf.inputs["Emission Color"].default_value = (emission[0], emission[1], emission[2], 1.0)
		bsdf.inputs["Emission Strength"].default_value = emission_strength
	return m


def _hash_seed(text):
	return sum((i + 1) * ord(ch) for i, ch in enumerate(text)) % 100000


def _tile_noise(size, terms, seed):
	"""可平铺的正弦叠加高度场，返回 [0,1] 浮点数组。"""
	rnd = random.Random(seed)
	wave = []
	for (fx, fy, amp) in terms:
		wave.append((fx, fy, amp, rnd.random() * math.tau))
	buf = [0.0] * (size * size)
	amp_sum = sum(abs(a) for _, _, a, _ph in wave) or 1.0
	inv = 1.0 / size
	tau = math.tau
	for y in range(size):
		row = y * size
		for x in range(size):
			v = 0.0
			for (fx, fy, amp, ph) in wave:
				v += amp * math.sin(tau * (fx * x * inv + fy * y * inv) + ph)
			buf[row + x] = 0.5 + 0.5 * v / amp_sum
	return buf


def _srgb(v):
	return clampf(v, 0.0, 1.0) ** (1.0 / 2.2)


def _make_surface_images(name, base, style, size=192):
	"""按风格生成可平铺的反照率贴图与法线贴图（存 PNG 并打包进 GLB）。"""
	seed = _hash_seed(name)
	coarse = _tile_noise(size, [(2, 1, 1.0), (1, 2, 0.8), (3, 3, 0.5)], seed)
	fine = _tile_noise(size, [(7, 5, 1.0), (9, 9, 0.7), (13, 7, 0.5)], seed + 17)
	alb = [0.0] * (size * size * 4)
	height = [0.0] * (size * size)
	tau = math.tau
	for y in range(size):
		row = y * size
		for x in range(size):
			i = row + x
			c = coarse[i]
			f = fine[i]
			r, g, b = base[0], base[1], base[2]
			if style == 'cloth':
				w = 0.5 + 0.25 * (math.sin(tau * 15 * x / size) + math.sin(tau * 15 * y / size))
				shade = 0.955 + 0.05 * w
				if c < 0.42:
					shade *= 0.84 + 0.24 * (c / 0.42)
				h = 0.4 * c + 0.2 * f + 0.15 * w
			elif style == 'skin':
				shade = 0.95 + 0.07 * c + 0.02 * f
				if c > 0.72:
					t = min(1.0, (c - 0.72) / 0.20) * 0.4
					r *= 1.0 - 0.22 * t
					g *= 1.0 - 0.26 * t
					b *= 1.0 - 0.28 * t
				h = 0.5 * c + 0.5 * f
			elif style == 'leather':
				shade = 0.88 + 0.14 * c + 0.04 * f
				h = 0.45 * c + 0.55 * f
			elif style == 'fur':
				s = math.sin(tau * 18 * y / size + 4.0 * c)
				shade = 0.95 + 0.05 * f + 0.02 * c
				h = 0.85 * c + 0.15 * f + 0.008 * (0.5 + 0.5 * s)
			elif style == 'wood':
				s = math.sin(tau * 18 * x / size + 5.0 * c)
				shade = 0.90 + 0.10 * s
				h = 0.4 * c + 0.25 * f + 0.3 * (0.5 + 0.5 * s)
			elif style == 'stone':
				shade = 0.86 + 0.18 * c + 0.06 * f
				h = 0.6 * c + 0.4 * f
			elif style == 'hair':
				s = math.sin(tau * 40 * y / size + 5.0 * f)
				shade = 0.84 + 0.10 * s
				h = 0.35 * c + 0.35 * f + 0.3 * (0.5 + 0.5 * s)
			elif style == 'bone':
				shade = 0.90 + 0.10 * f
				if f > 0.76:
					shade *= 0.88
				h = 0.5 * f + 0.5 * c
			else:
				shade = 0.9 + 0.15 * c
				h = 0.5 * c + 0.5 * f
			# Stylized Realism: controlled hue shift + wear variation
			warm = (c - 0.5) * 0.10
			r = r * (1.0 + warm) + 0.02 * (f - 0.5)
			g = g * (1.0 - 0.01 * abs(c - 0.5)) + 0.01 * (f - 0.5)
			b = b * (1.0 - warm) - 0.015 * (c - 0.5)
			alb[i * 4] = clampf(r * shade, 0.0, 1.0)
			alb[i * 4 + 1] = clampf(g * shade, 0.0, 1.0)
			alb[i * 4 + 2] = clampf(b * shade, 0.0, 1.0)
			alb[i * 4 + 3] = 1.0
			height[i] = h
	# normal: height-field central difference (slightly stronger micro-surface)
	nrm = [0.0] * (size * size * 4)
	strength = 2.6
	for y in range(size):
		ym = ((y - 1) % size) * size
		yp = ((y + 1) % size) * size
		row = y * size
		for x in range(size):
			xm = (x - 1) % size
			xp = (x + 1) % size
			i = row + x
			dx = (height[row + xp] - height[row + xm]) * strength
			dy = (height[yp + x] - height[ym + x]) * strength
			nx, ny, nz = -dx, -dy, 1.0
			l = math.sqrt(nx * nx + ny * ny + nz * nz)
			nrm[i * 4] = nx / l * 0.5 + 0.5
			nrm[i * 4 + 1] = ny / l * 0.5 + 0.5
			nrm[i * 4 + 2] = nz / l * 0.5 + 0.5
			nrm[i * 4 + 3] = 1.0
	img_a = bpy.data.images.new(name + "_alb", size, size, alpha=True)
	img_a.pixels.foreach_set(alb)
	img_a.pack()
	img_n = bpy.data.images.new(name + "_nrm", size, size, alpha=True)
	img_n.colorspace_settings.name = 'Non-Color'
	img_n.pixels.foreach_set(nrm)
	img_n.pack()
	return img_a, img_n


STYLE_PBR = {
	'wood': (0.72, 0.0), 'stone': (0.88, 0.0), 'fur': (0.86, 0.0),
	'skin': (0.58, 0.0), 'cloth': (0.90, 0.0), 'leather': (0.60, 0.0),
	'bone': (0.78, 0.0), 'plain': (0.5, 0.0),
}


def tex_material(name, color, roughness=0.95, style='cloth', normal_strength=0.55,
				 size=192, normal=True, metallic=0.0):
	"""贴图材质：程序化反照率（+ 可选法线），glTF 导出为内嵌 PNG。

	size/normal 用于控制纹理体积预算：小物件 96 且关闭法线，单位/建筑 128~192 开法线。
	"""
	if roughness >= 0.94 and style in STYLE_PBR:
		roughness = STYLE_PBR[style][0]
	size = max(size, 192 if normal else 128)
	if name in _TEX_CACHE:
		return _TEX_CACHE[name]
	m = bpy.data.materials.new(name)
	m.use_nodes = True
	nt = m.node_tree
	bsdf = nt.nodes.get("Principled BSDF")
	bsdf.inputs["Base Color"].default_value = (1.0, 1.0, 1.0, 1.0)
	bsdf.inputs["Roughness"].default_value = roughness
	bsdf.inputs["Metallic"].default_value = metallic
	if style != 'plain':
		img_a, img_n = _make_surface_images(name, color, style, size=size)
		ta = nt.nodes.new("ShaderNodeTexImage")
		ta.image = img_a
		ta.location = (-440, 260)
		nt.links.new(ta.outputs["Color"], bsdf.inputs["Base Color"])
		if normal:
			tn = nt.nodes.new("ShaderNodeTexImage")
			tn.image = img_n
			tn.location = (-440, -120)
			nm = nt.nodes.new("ShaderNodeNormalMap")
			nm.location = (-160, -120)
			nm.inputs["Strength"].default_value = normal_strength
			nt.links.new(tn.outputs["Color"], nm.inputs["Color"])
			nt.links.new(nm.outputs["Normal"], bsdf.inputs["Normal"])
	else:
		bsdf.inputs["Base Color"].default_value = (color[0], color[1], color[2], 1.0)
	_TEX_CACHE[name] = m
	return m


def uv_unwrap_all(tile=4.0, margin=0.02):
	"""为所有网格智能展开 UV 并平铺，供贴图采样。"""
	for ob in [o for o in bpy.context.scene.objects if o.type == 'MESH']:
		if not ob.data.materials:
			continue
		bpy.ops.object.select_all(action='DESELECT')
		ob.select_set(True)
		bpy.context.view_layer.objects.active = ob
		bpy.ops.object.mode_set(mode='EDIT')
		bpy.ops.mesh.select_all(action='SELECT')
		bpy.ops.uv.smart_project(angle_limit=math.radians(66.0), island_margin=margin)
		bpy.ops.object.mode_set(mode='OBJECT')
		uv = ob.data.uv_layers.active
		if uv is None:
			continue
		for d in uv.data:
			d.uv.x = (d.uv.x * tile) % 1.0
			d.uv.y = (d.uv.y * tile) % 1.0


def _add_bevel(ob, width, segments=2):
	if width <= 0.0:
		return
	md = ob.modifiers.new("Bevel", 'BEVEL')
	md.width = width
	md.segments = segments
	md.limit_method = 'ANGLE'
	md.angle_limit = math.radians(35.0)
	md.use_clamp_overlap = True


def _add_solidify(ob, thickness):
	md = ob.modifiers.new("Solidify", 'SOLIDIFY')
	md.thickness = thickness
	md.offset = 0.0


def _set_smooth(ob, smooth=True):
	if not smooth:
		return
	for poly in ob.data.polygons:
		poly.use_smooth = True


def new_mesh_object(name, verts, faces, material, loc=(0.0, 0.0, 0.0), rot=(0.0, 0.0, 0.0),
					bevel=0.006, bevel_segments=2, smooth=False):
	me = bpy.data.meshes.new(name)
	me.from_pydata(verts, [], faces)
	me.validate()
	bm = bmesh.new()
	bm.from_mesh(me)
	bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
	bm.to_mesh(me)
	bm.free()
	for poly in me.polygons:
		poly.use_smooth = smooth
	ob = bpy.data.objects.new(name, me)
	bpy.context.scene.collection.objects.link(ob)
	ob.location = loc
	ob.rotation_euler = rot
	me.materials.append(material)
	_add_bevel(ob, bevel, bevel_segments)
	return ob


# ---------------------------------------------------------------- 几何基元


def ellipsoid(name, radius, loc, material, scale=(1.0, 1.0, 1.0), rot=(0.0, 0.0, 0.0),
			  segments=16, rings=10, smooth=True):
	"""平滑椭球：有机体块的基本单元（躯干/四肢/头部）。"""
	bpy.ops.mesh.primitive_uv_sphere_add(segments=segments, ring_count=rings, radius=radius,
										 location=loc, rotation=rot)
	ob = bpy.context.active_object
	ob.name = name
	ob.scale = scale
	_set_smooth(ob, smooth)
	ob.data.materials.append(material)
	bpy.ops.object.transform_apply(location=False, rotation=False, scale=True)
	return ob


def capsule_between(name, a, b, radius, material, scale_yz=(1.0, 1.0), segments=14, rings=8):
	"""两点之间的胶囊状体块（鹿角/手指）。"""
	va, vb = Vector(a), Vector(b)
	d = vb - va
	length = max(d.length, 0.0001)
	ob = ellipsoid(name, radius, (va + vb) * 0.5, material,
				   scale=(scale_yz[0], scale_yz[1], length / (2.0 * radius)),
				   segments=segments, rings=rings)
	ob.rotation_mode = 'QUATERNION'
	ob.rotation_quaternion = d.to_track_quat('Z', 'Y')
	return ob


def tube(name, z0, z1, r0, r1, loc, material, segments=16, jag_bottom=0.0, jag_top=0.0,
		 thickness=0.0, seed=1, rot=(0.0, 0.0, 0.0), smooth=True):
	"""竖直圆管（衣裤/护腕）；jag 为下摆/上摆的随机撕裂深度，thickness>0 时加厚。"""
	rnd = random.Random(seed)
	verts = []
	for i in range(segments):
		a = 2.0 * math.pi * i / segments
		z = z0 - (rnd.random() * jag_bottom if jag_bottom > 0.0 else 0.0)
		verts.append((math.cos(a) * r0, math.sin(a) * r0, z))
	for i in range(segments):
		a = 2.0 * math.pi * i / segments
		z = z1 + (rnd.random() * jag_top if jag_top > 0.0 else 0.0)
		verts.append((math.cos(a) * r1, math.sin(a) * r1, z))
	faces = []
	for i in range(segments):
		j = (i + 1) % segments
		faces.append((i, j, segments + j, segments + i))
	ob = new_mesh_object(name, verts, faces, material, loc, rot, bevel=0.0, smooth=smooth)
	if thickness > 0.0:
		_add_solidify(ob, thickness)
	return ob


def torus(name, major_r, minor_r, loc, material, rot=(0.0, 0.0, 0.0), major_seg=14, minor_seg=6):
	bpy.ops.mesh.primitive_torus_add(major_radius=major_r, minor_radius=minor_r,
									 major_segments=major_seg, minor_segments=minor_seg,
									 location=loc, rotation=rot)
	ob = bpy.context.active_object
	ob.name = name
	_set_smooth(ob, True)
	ob.data.materials.append(material)
	return ob


def box(name, size, loc, material, rot=(0.0, 0.0, 0.0), taper=(1.0, 1.0), bevel=0.008, bevel_segments=2, smooth=False):
	sx, sy, sz = size
	bx, by = sx * 0.5, sy * 0.5
	tx, ty = bx * taper[0], by * taper[1]
	hz = sz * 0.5
	verts = [
		(-bx, -by, -hz), (bx, -by, -hz), (bx, by, -hz), (-bx, by, -hz),
		(-tx, -ty, hz), (tx, -ty, hz), (tx, ty, hz), (-tx, ty, hz),
	]
	faces = [
		(0, 3, 2, 1), (4, 5, 6, 7), (0, 1, 5, 4),
		(1, 2, 6, 5), (2, 3, 7, 6), (3, 0, 4, 7),
	]
	return new_mesh_object(name, verts, faces, material, loc, rot, bevel, bevel_segments, smooth)


def block_x(name, x0, x1, hy0, hz0, hy1, hz1, loc, material, bevel=0.004, bevel_segments=2):
	"""沿 X 方向收窄的楔块（斧刃）。"""
	verts = [
		(x0, -hy0, -hz0), (x0, hy0, -hz0), (x0, hy0, hz0), (x0, -hy0, hz0),
		(x1, -hy1, -hz1), (x1, hy1, -hz1), (x1, hy1, hz1), (x1, -hy1, hz1),
	]
	faces = [
		(0, 3, 2, 1), (4, 5, 6, 7), (0, 1, 5, 4),
		(1, 2, 6, 5), (2, 3, 7, 6), (3, 0, 4, 7),
	]
	return new_mesh_object(name, verts, faces, material, loc, (0, 0, 0), bevel, bevel_segments, False)


def cylinder(name, r_bottom, r_top, depth, loc, material, rot=(0.0, 0.0, 0.0), segments=16,
			 bevel=0.0, smooth=True):
	verts = []
	for i in range(segments):
		a = 2.0 * math.pi * i / segments
		verts.append((math.cos(a) * r_bottom, math.sin(a) * r_bottom, -depth * 0.5))
	for i in range(segments):
		a = 2.0 * math.pi * i / segments
		verts.append((math.cos(a) * r_top, math.sin(a) * r_top, depth * 0.5))
	faces = []
	for i in range(segments):
		j = (i + 1) % segments
		faces.append((i, j, segments + j, segments + i))
	faces.append(tuple(range(segments - 1, -1, -1)))
	faces.append(tuple(range(segments, segments * 2)))
	return new_mesh_object(name, verts, faces, material, loc, rot, bevel, 2, smooth)


def limb(name, a, b, r0, r1, material, segments=14):
	"""两点之间的锥形圆柱（四肢骨干，配合关节点球体使用）。"""
	va, vb = Vector(a), Vector(b)
	d = vb - va
	length = max(d.length, 0.001)
	ob = cylinder(name, r0, r1, length, (va + vb) * 0.5, material, segments=segments, smooth=True)
	ob.rotation_mode = 'QUATERNION'
	ob.rotation_quaternion = d.to_track_quat('Z', 'Y')
	return ob


def ragged_limb(name, a, b, r0, r1, material, segments=16, jag=0.04, thickness=0.008,
				seed=1, radial=0.15, smooth=True):
	"""沿任意轴向的锥形布管，底端撕裂（短袖/裤腿），可加厚。"""
	va, vb = Vector(a), Vector(b)
	d = vb - va
	length = max(d.length, 0.001)
	rnd = random.Random(seed)
	verts = []
	bottom = []
	for i in range(segments):
		ang = 2.0 * math.pi * i / segments
		rr = r0 * (1.0 + (rnd.random() - 0.5) * radial)
		bottom.append(len(verts))
		verts.append((math.cos(ang) * rr, math.sin(ang) * rr, -rnd.random() * jag))
	top = []
	for i in range(segments):
		ang = 2.0 * math.pi * i / segments
		top.append(len(verts))
		verts.append((math.cos(ang) * r1, math.sin(ang) * r1, length))
	faces = []
	for i in range(segments):
		j = (i + 1) % segments
		faces.append((bottom[i], bottom[j], top[j], top[i]))
	ob = new_mesh_object(name, verts, faces, material, (0, 0, 0), (0, 0, 0), bevel=0.0, smooth=smooth)
	if thickness > 0.0:
		_add_solidify(ob, thickness)
	ob.rotation_mode = 'QUATERNION'
	ob.rotation_quaternion = d.to_track_quat('Z', 'Y')
	ob.location = va
	return ob


def sculpted_head(name, material, loc, scale, rot=(0.0, 0.0, 0.0), jaw_width=1.0,
				  nose_strength=1.0, chin_drop=1.0, cheek_hollow=1.0):
	"""Stylized Realism sculpted head: single continuous mesh with brow/eye socket/cheek/nose/lips/jaw/chin anatomy."""
	bpy.ops.mesh.primitive_uv_sphere_add(segments=40, ring_count=22, radius=1.0, location=(0, 0, 0))
	ob = bpy.context.active_object
	ob.name = name
	me = ob.data

	def g(d, s):
		return math.exp(-(d * d) / (2.0 * s * s))

	for v in me.vertices:
		x, y, z = v.co.x, v.co.y, v.co.z
		if y < 0.0:
			y *= 0.92
		if z > 0.55:
			t = (z - 0.55) / 0.45
			x *= 1.0 - 0.12 * t
			y *= 1.0 - 0.05 * t
		if y > 0.0:
			for sx in (-1.0, 1.0):
				k = g(math.sqrt((abs(x) - 0.68) ** 2 + (abs(z) - 0.28) ** 2), 0.16)
				y -= 0.028 * k
			k = g(math.sqrt(x * x + (z - 0.56) ** 2), 0.34)
			y += 0.030 * k
		for sx in (-1.0, 1.0):
			d = math.sqrt(((x - sx * 0.36) * 0.95) ** 2 + ((y - 0.86) * 0.72) ** 2 + ((z - 0.10) * 1.5) ** 2)
			k = g(d, 0.17)
			if y > 0.0:
				x -= (x - sx * 0.33) * 0.20 * k
				y -= 0.075 * k
			k_lid = g(math.sqrt((x - sx * 0.36) ** 2 + (z - 0.25) ** 2), 0.115)
			if y > 0.0:
				y += 0.028 * k_lid
		for sx in (-1.0, 1.0):
			k = g(math.sqrt((x - sx * 0.36) ** 2 + (y - 0.84) ** 2 + (z - 0.38) ** 2), 0.135)
			if y > 0.0:
				y += 0.060 * k
				z += 0.006 * k
		for sx in (-1.0, 1.0):
			k = g(math.sqrt((x - sx * 0.56) ** 2 + (y - 0.68) ** 2 + (z + 0.02) ** 2), 0.155)
			if y > 0.0:
				y += 0.042 * k
				x += sx * 0.020 * k
			k2 = g(math.sqrt((x - sx * 0.58) ** 2 + (y - 0.78) ** 2 + (z + 0.24) ** 2), 0.165)
			if y > 0.0:
				y -= 0.052 * k2 * cheek_hollow
		if y > 0.0:
			nb = g(math.sqrt(x * x + ((y - 0.93) * 0.35) ** 2 + ((z - 0.16) * 0.42) ** 2), 0.21)
			y += 0.085 * nb * nose_strength
			nt = g(math.sqrt((x * 1.15) ** 2 + ((y - 0.97) * 0.40) ** 2 + ((z + 0.10) * 0.55) ** 2), 0.145)
			y += 0.105 * nt * nose_strength
			z -= 0.012 * nt * nose_strength
			for sx in (-1.0, 1.0):
				nw = g(math.sqrt((x - sx * 0.145) ** 2 + ((y - 0.93) * 0.45) ** 2 + ((z + 0.12) * 0.60) ** 2), 0.105)
				y += 0.042 * nw * nose_strength
				x += sx * 0.010 * nw
			ph = g(math.sqrt(x * x + (z + 0.265) ** 2), 0.075)
			y -= 0.018 * ph
			ul = g(math.sqrt((x * 0.85) ** 2 + ((z + 0.345) * 1.45) ** 2), 0.145)
			y += 0.036 * ul
			ll = g(math.sqrt((x * 0.90) ** 2 + ((z + 0.455) * 1.55) ** 2), 0.135)
			y += 0.042 * ll
			crease = g(math.sqrt((x * 0.58) ** 2 + ((z + 0.405) * 2.8) ** 2), 0.13)
			y -= 0.040 * crease
			for sx in (-1.0, 1.0):
				corner = g(math.sqrt((x - sx * 0.26) ** 2 + ((z + 0.405) * 1.2) ** 2), 0.085)
				y -= 0.022 * corner
			ch = g(math.sqrt((x * 1.2) ** 2 + ((y - 0.72) * 0.35) ** 2 + ((z + 0.64) * 0.80) ** 2), 0.19)
			y += 0.062 * ch * chin_drop
			z -= 0.050 * ch * chin_drop
		if z < -0.18:
			t = min(1.0, (-z - 0.18) / 0.82)
			if y > 0.0:
				y += 0.055 * t * t * y
			z -= 0.045 * t * chin_drop
			x *= 1.0 - 0.30 * t
		if z < -0.72 and y > 0.0:
			y -= 0.04 * (-z - 0.72) / 0.28
		if jaw_width != 1.0 and z < -0.10:
			t = min(1.0, (-z - 0.10) / 0.80)
			k_j = g(math.sqrt((abs(x) - 0.52) ** 2 + (z + 0.42) ** 2), 0.24)
			x *= 1.0 + (jaw_width - 1.0) * (0.55 * t + 0.45 * k_j)
		v.co = Vector((x, y, z))
	me.update()
	for poly in me.polygons:
		poly.use_smooth = True
	me.materials.append(material)
	ob.scale = scale
	ob.location = loc
	ob.rotation_euler = rot
	bpy.ops.object.transform_apply(location=False, rotation=False, scale=True)
	return ob


def hair_cap(name, material, loc, scale, rot=(0.0, 0.0, 0.0), segments=28, rings=10, seed=7):
	"""贴合颅顶的发帽：截断球壳 + 锯齿发际线（前额后退、后脑下延）。"""
	rnd = random.Random(seed)
	verts = [(0.0, 0.0, 1.045 * 0.97)]
	ring_idx = []
	for i in range(rings + 1):
		t = 0.10 + 0.90 * (i / rings)
		ring = []
		for j in range(segments):
			a = 2.0 * math.pi * j / segments
			theta_max = math.radians(92.0 - 34.0 * math.cos(a))
			theta = theta_max * t + math.radians(rnd.random() * 7.0 - 3.5) * t
			x = math.sin(theta) * math.sin(a)
			y = math.sin(theta) * math.cos(a)
			z = math.cos(theta)
			strand = math.sin(a * 26.0 + 2.4 * math.sin(a * 3.0 + 0.7) + 0.35 * math.sin(theta * 5.0))
			r = 1.045 * (1.0 + 0.020 * strand)
			ring.append(len(verts))
			verts.append((x * r, y * r, z * r * 0.97))
		ring_idx.append(ring)
	faces = []
	for j in range(segments):
		k = (j + 1) % segments
		faces.append((0, ring_idx[0][k], ring_idx[0][j]))
	for i in range(rings):
		for j in range(segments):
			k = (j + 1) % segments
			faces.append((ring_idx[i][j], ring_idx[i][k], ring_idx[i + 1][k], ring_idx[i + 1][j]))
	ob = new_mesh_object(name, verts, faces, material, (0, 0, 0), (0, 0, 0), bevel=0.0, smooth=True)
	_add_solidify(ob, 0.010)
	ob.location = loc
	ob.rotation_euler = rot
	ob.scale = scale
	bpy.ops.object.transform_apply(location=False, rotation=False, scale=True)
	return ob


def paint_face(ob, socket_dirs, socket_deg=26.0, mouth_deg_z=-0.44, mouth_half_z=0.17,
			   mouth_half_x=0.42, mouth_gate_y=0.5):
	"""按方向角压暗眼窝/口腔区域（顶点色），避免贴片式黑块。"""
	attr = ob.data.color_attributes.get("Col")
	if attr is None:
		return
	for i, v in enumerate(ob.data.vertices):
		n = v.co.normalized()
		shade = 1.0
		for d in socket_dirs:
			ang = math.degrees(math.acos(clampf(n.dot(d), -1.0, 1.0)))
			if ang < socket_deg:
				shade = min(shade, 0.22 + 0.78 * (ang / socket_deg))
		if n.y > mouth_gate_y and abs(n.x) < mouth_half_x and abs(n.z - mouth_deg_z) < mouth_half_z:
			t = max(abs(n.x) / mouth_half_x, abs(n.z - mouth_deg_z) / mouth_half_z)
			shade = min(shade, 0.22 + 0.60 * clampf(t, 0.0, 1.0))
		c = attr.data[i].color
		attr.data[i].color = (c[0] * shade, c[1] * shade, c[2] * shade, 1.0)


def loft_y(name, sections, material, segments=18, smooth=True):
	"""沿 Y 轴放样的旋转体（鹿/狼等动物躯干），sections=[(y, rx, rz, zc)]。"""
	verts = []
	rings = []
	for (y, rx, rz, zc) in sections:
		ring = []
		for i in range(segments):
			a = 2.0 * math.pi * i / segments
			ring.append(len(verts))
			verts.append((math.cos(a) * rx, y, zc + math.sin(a) * rz))
		rings.append(ring)
	faces = []
	for r in range(len(rings) - 1):
		for i in range(segments):
			j = (i + 1) % segments
			faces.append((rings[r][i], rings[r][j], rings[r + 1][j], rings[r + 1][i]))
	faces.append(tuple(reversed(rings[0])))
	faces.append(tuple(rings[-1]))
	return new_mesh_object(name, verts, faces, material, (0, 0, 0), (0, 0, 0), bevel=0.0, smooth=smooth)


def loft_z(name, sections, material, segments=18, smooth=True):
	"""沿 Z 轴放样的旋转体（躯干/衣身），sections=[(z, rx, ry, yc)]。"""
	verts = []
	rings = []
	for (z, rx, ry, yc) in sections:
		ring = []
		for i in range(segments):
			a = 2.0 * math.pi * i / segments
			ring.append(len(verts))
			verts.append((math.cos(a) * rx, yc + math.sin(a) * ry, z))
		rings.append(ring)
	faces = []
	for r in range(len(rings) - 1):
		for i in range(segments):
			j = (i + 1) % segments
			faces.append((rings[r][i], rings[r][j], rings[r + 1][j], rings[r + 1][i]))
	faces.append(tuple(reversed(rings[0])))
	faces.append(tuple(rings[-1]))
	return new_mesh_object(name, verts, faces, material, (0, 0, 0), (0, 0, 0), bevel=0.0, smooth=smooth)


def empty(name, loc, rot=(0.0, 0.0, 0.0)):
	ob = bpy.data.objects.new(name, None)
	ob.empty_display_type = 'PLAIN_AXES'
	ob.empty_display_size = 0.08
	bpy.context.scene.collection.objects.link(ob)
	ob.location = loc
	ob.rotation_euler = rot
	return ob


def parent_to(child, parent):
	bpy.context.view_layer.update()
	world = child.matrix_world.copy()
	child.parent = parent
	child.matrix_world = world
	bpy.context.view_layer.update()


# ---------------------------------------------------------------- 配色（低饱和灰烬调）


def palette_zombie():
	return {
		"skin": make_material("skin", (0.40, 0.46, 0.35), 0.9),
		"skin_dark": make_material("skin_dark", (0.33, 0.38, 0.29), 0.9),
		"cloth": make_material("cloth", (0.29, 0.27, 0.24), 0.98),
		"cloth_dark": make_material("cloth_dark", (0.21, 0.20, 0.18), 0.98),
		"pants": make_material("pants", (0.225, 0.22, 0.20), 0.98),
		"shoe": make_material("shoe", (0.10, 0.09, 0.08), 0.95),
		"wound": make_material("wound", (0.30, 0.07, 0.06), 0.85),
		"eye": make_material("eye", (0.85, 0.95, 0.55), 0.5, emission=(0.72, 0.88, 0.35), emission_strength=1.8),
		"bone": make_material("bone", (0.80, 0.78, 0.68), 0.85),
		"leather": make_material("leather", (0.28, 0.20, 0.13), 0.9),
		"hair": make_material("hair", (0.11, 0.12, 0.09), 1.0),
	}


# ---------------------------------------------------------------- 顶点色 / 布料工具


def clampf(v, lo, hi):
	return lo if v < lo else (hi if v > hi else v)


def vc_material(name, roughness=0.95, metallic=0.0):
	"""顶点色材质：Base Color 直接取网格顶点色（glTF 导出为 COLOR_0）。"""
	m = make_material(name, (1.0, 1.0, 1.0), roughness, metallic)
	nt = m.node_tree
	bsdf = nt.nodes.get("Principled BSDF")
	attr = nt.nodes.new("ShaderNodeVertexColor")
	attr.layer_name = "Col"
	nt.links.new(attr.outputs["Color"], bsdf.inputs["Base Color"])
	return m


def add_vcol(ob, base, variation=0.10, dirt=0.0, seed=0, z_min=0.0, z_max=1.9):
	"""写入顶点色：基色 + 噪声斑驳 + 底部污渍（按世界坐标计算）。"""
	if not USE_VERTEX_COLORS:
		return
	bpy.context.view_layer.update()
	me = ob.data
	attr = me.color_attributes.get("Col")
	if attr is None:
		attr = me.color_attributes.new(name="Col", type='FLOAT_COLOR', domain='POINT')
	me.color_attributes.active_color = attr
	rnd = random.Random(seed)
	mw = ob.matrix_world
	for i, v in enumerate(me.vertices):
		co = mw @ v.co
		n = noise.noise(Vector((co.x * 7.0 + seed * 1.7, co.y * 7.0 - seed, co.z * 6.0)))
		k = 1.0 + n * variation
		if dirt > 0.0:
			t = clampf((z_max - co.z) / max(z_max - z_min, 0.001), 0.0, 1.0)
			k -= dirt * t * (0.5 + 0.5 * rnd.random())
		k = clampf(k, 0.35, 1.12)
		attr.data[i].color = (clampf(base[0] * k, 0.0, 1.0),
							  clampf(base[1] * k, 0.0, 1.0),
							  clampf(base[2] * k, 0.0, 1.0), 1.0)


def jag_bottom(ob, depth, seed=1, radial=0.0):
	"""撕裂下摆：最低一圈顶点下移并做轻微径向抖动。"""
	rnd = random.Random(seed)
	me = ob.data
	zmin = min(v.co.z for v in me.vertices)
	for v in me.vertices:
		if v.co.z <= zmin + 0.005:
			v.co.z -= rnd.random() * depth
			if radial > 0.0:
				s = 1.0 + (rnd.random() - 0.5) * radial
				v.co.x *= s
				v.co.y *= s
	me.update()


def weight_by_z(ob, arm, stops):
	"""按高度在骨骼之间线性插值权重（stops 升序：[(z, {bone: weight})]）。"""
	groups = {}
	for v in ob.data.vertices:
		z = v.co.z
		if z <= stops[0][0]:
			w = stops[0][1]
		elif z >= stops[-1][0]:
			w = stops[-1][1]
		else:
			w = stops[-1][1]
			for i in range(len(stops) - 1):
				z0, w0 = stops[i]
				z1, w1 = stops[i + 1]
				if z0 <= z <= z1:
					t = (z - z0) / max(z1 - z0, 1e-6)
					w = {}
					for b in set(list(w0.keys()) + list(w1.keys())):
						w[b] = w0.get(b, 0.0) * (1.0 - t) + w1.get(b, 0.0) * t
					break
		for b, wt in w.items():
			if wt <= 0.001:
				continue
			g = groups.get(b)
			if g is None:
				g = ob.vertex_groups.new(name=b)
				groups[b] = g
			g.add([v.index], wt, 'REPLACE')
	md = ob.modifiers.new("Armature", 'ARMATURE')
	md.object = arm
	ob.parent = arm


# ---------------------------------------------------------------- 模型：丧尸


def build_zombie_normal():
	"""标准丧尸：驼背、瘦削肌肉体块、破旧衣裤、撕裂伤口、发光眼。"""
	p = palette_zombie()
	root = empty("ModelRoot", (0, 0, 0))

	# ---- 躯干（叠置椭球：盆骨 / 腹 / 胸，向前弓背）
	hips = ellipsoid("hips", 0.16, (0, 0.0, 0.94), p["pants"], scale=(1.0, 0.80, 0.70))
	parent_to(hips, root)
	belly = ellipsoid("belly", 0.155, (0, 0.012, 1.09), p["skin"], scale=(1.02, 0.80, 0.92))
	parent_to(belly, root)
	chest = ellipsoid("chest", 0.175, (0, 0.035, 1.30), p["skin"], scale=(1.18, 0.82, 0.95), rot=(-0.12, 0, 0))
	parent_to(chest, root)

	# 破旧上衣：放样的 V 形衣身（宽肩窄腰）+ 撕裂布条
	shirt = loft_z("shirt", [
		(0.86, 0.190, 0.150, 0.02),
		(0.98, 0.180, 0.140, 0.02),
		(1.12, 0.200, 0.150, 0.025),
		(1.26, 0.235, 0.165, 0.03),
		(1.35, 0.248, 0.155, 0.03),
		(1.41, 0.215, 0.140, 0.03),
	], p["cloth"], segments=20)
	parent_to(shirt, root)
	for i, (sx, ang) in enumerate(((-0.09, 0.25), (0.0, -0.15), (0.10, 0.1))):
		rag = box("rag_%d" % i, (0.075, 0.02, 0.12), (sx, 0.17, 0.84), p["cloth_dark"], rot=(0.1, ang, 0.05), bevel=0.006)
		parent_to(rag, root)
	# 胸口撕裂：露出皮肤与伤口
	tear = ellipsoid("chest_tear", 0.055, (0.045, 0.19, 1.17), p["skin"], scale=(1.0, 0.22, 1.35), segments=12, rings=8)
	parent_to(tear, root)
	wound = ellipsoid("chest_wound", 0.038, (0.045, 0.202, 1.17), p["wound"], scale=(1.0, 0.16, 1.20), segments=12, rings=8)
	parent_to(wound, root)
	# 腰带 + 铜扣
	belt = torus("belt", 0.215, 0.024, (0, 0.02, 0.905), p["leather"], rot=(0, 0, 0), major_seg=18, minor_seg=6)
	parent_to(belt, root)
	buckle = box("buckle", (0.055, 0.02, 0.045), (0, 0.225, 0.905), p["bone"], bevel=0.006)
	parent_to(buckle, root)

	# ---- 肩 / 颈 / 头
	for side, sx in (("left", -1.0), ("right", 1.0)):
		sh = ellipsoid("shoulder_" + side, 0.085, (sx * 0.22, 0.02, 1.385), p["skin"], scale=(1.0, 0.95, 0.85))
		parent_to(sh, root)
	neck = limb("neck", (0, 0.03, 1.42), (0, 0.055, 1.585), 0.066, 0.055, p["skin"], segments=14)
	parent_to(neck, root)
	head = sculpted_head("head", p["skin"], (0, 0.055, 1.67), (0.152, 0.163, 0.186), (-0.12, 0, 0))
	parent_to(head, root)
	for side, sx in (("left", -1.0), ("right", 1.0)):
		ear = ellipsoid("ear_" + side, 0.03, (sx * 0.147, 0.02, 1.65), p["skin_dark"], scale=(0.22, 0.75, 1.0), segments=10, rings=6)
		parent_to(ear, root)
		# 眼窝暗底 + 发光小眼球
		eye_dark = ellipsoid("eye_dark_" + side, 0.032, (sx * 0.055, 0.186, 1.70), p["cloth_dark"], scale=(1.0, 0.22, 0.75), segments=12, rings=6)
		parent_to(eye_dark, root)
		eye = ellipsoid("eye_" + side, 0.016, (sx * 0.055, 0.196, 1.70), p["eye"], scale=(1.0, 0.55, 1.0), segments=12, rings=6)
		parent_to(eye, root)
	# 嘴缝 + 两颗獠牙
	mouth = ellipsoid("mouth", 0.055, (0, 0.204, 1.607), p["cloth_dark"], scale=(1.0, 0.10, 0.18), segments=14, rings=6)
	parent_to(mouth, root)
	for i, dx in enumerate((-0.028, 0.028)):
		tooth = box("tooth_%d" % i, (0.012, 0.008, 0.020), (dx, 0.209, 1.604), p["bone"], bevel=0.001)
		parent_to(tooth, root)
	# 头皮伤口（秃顶 + 血迹）
	scalp = ellipsoid("scalp_wound", 0.045, (-0.035, 0.01, 1.835), p["wound"], scale=(1.0, 0.75, 0.10), segments=12, rings=8, rot=(-0.12, 0, 0.1))
	parent_to(scalp, root)
	# 背部隆起（驼背）
	hump = ellipsoid("hump", 0.11, (0, -0.10, 1.40), p["skin"], scale=(1.15, 0.8, 0.75))
	parent_to(hump, root)

	# ---- 手臂（肩部枢轴；静止姿态自然下垂，由 rig 旋转前伸）
	for side, x in (("left", -0.285), ("right", 0.285)):
		sh = empty("arm_" + side, (x, 0.02, 1.39))
		parent_to(sh, root)
		upper = limb("upper_arm_" + side, (x, 0.02, 1.375), (x, 0.025, 1.07), 0.070, 0.055, p["skin"])
		parent_to(upper, sh)
		elbow = ellipsoid("elbow_" + side, 0.057, (x, 0.025, 1.06), p["skin"], scale=(1.0, 1.0, 0.95), segments=12, rings=8)
		parent_to(elbow, sh)
		fore = limb("forearm_" + side, (x, 0.03, 1.05), (x, 0.045, 0.77), 0.055, 0.043, p["skin"])
		parent_to(fore, sh)
		palm = ellipsoid("hand_" + side, 0.052, (x, 0.045, 0.715), p["skin_dark"], scale=(1.0, 1.15, 0.95), segments=12, rings=8)
		parent_to(palm, sh)
		# 三指 + 拇指（微微蜷曲）
		for f in range(3):
			fx = x + (f - 1) * 0.028
			finger = capsule_between("finger_%s_%d" % (side, f), (fx, 0.06, 0.685), (fx, 0.085, 0.635), 0.017, p["skin_dark"], segments=8, rings=6)
			parent_to(finger, sh)
		thumb = capsule_between("thumb_" + side, (x + (-0.045 if side == "left" else 0.045), 0.085, 0.70), (x + (-0.06 if side == "left" else 0.06), 0.11, 0.665), 0.015, p["skin_dark"], segments=8, rings=6)
		parent_to(thumb, sh)
		if side == "right":
			wrap = tube("wrist_wrap_right", 0.755, 0.80, 0.048, 0.048, (x, 0.035, 0), p["cloth_dark"], segments=12, jag_bottom=0.01, thickness=0.005, seed=6)
			parent_to(wrap, sh)
		else:
			wrap = tube("wrist_wrap_left", 0.755, 0.80, 0.053, 0.053, (x, 0.035, 0), p["cloth_dark"], segments=12, jag_bottom=0.012, thickness=0.006, seed=5)
			parent_to(wrap, sh)
			arm_wound = ellipsoid("wound_arm", 0.032, (x, 0.075, 1.19), p["wound"], scale=(1.0, 0.35, 1.5), segments=10, rings=6)
			parent_to(arm_wound, sh)
		# 短袖（随臂摆动，遮住肩部接缝）
		sleeve = tube("sleeve_" + side, 1.07, 1.41, 0.095, 0.105, (x, 0.02, 0), p["cloth"], segments=14, jag_bottom=0.045, thickness=0.008, seed=3)
		parent_to(sleeve, sh)

	# ---- 腿（髋部枢轴）
	for side, x in (("left", -0.12), ("right", 0.12)):
		hip = empty("leg_" + side, (x, 0.0, 0.86))
		parent_to(hip, root)
		thigh = limb("thigh_" + side, (x, 0.0, 0.86), (x, 0.005, 0.47), 0.078, 0.060, p["skin"])
		parent_to(thigh, hip)
		knee = ellipsoid("knee_" + side, 0.058, (x, 0.005, 0.465), p["skin"], scale=(1.0, 1.0, 0.95), segments=12, rings=8)
		parent_to(knee, hip)
		shin = limb("shin_" + side, (x, 0.008, 0.455), (x, 0.02, 0.10), 0.060, 0.043, p["skin"])
		parent_to(shin, hip)
		boot = ellipsoid("boot_" + side, 0.062, (x, 0.015, 0.085), p["shoe"], scale=(1.0, 1.1, 1.15), segments=14, rings=8)
		parent_to(boot, hip)
		cuff = tube("boot_cuff_" + side, 0.055, 0.20, 0.072, 0.079, (x, 0.01, 0), p["shoe"], segments=12, thickness=0.006, seed=2)
		parent_to(cuff, hip)
		toe = ellipsoid("boot_toe_" + side, 0.055, (x, 0.095, 0.045), p["shoe"], scale=(1.1, 1.9, 0.75), segments=14, rings=8)
		parent_to(toe, hip)
		sole = box("sole_" + side, (0.135, 0.235, 0.028), (x, 0.05, 0.014), p["cloth_dark"], bevel=0.01)
		parent_to(sole, hip)
		pants = tube("pants_" + side, 0.14, 0.88, 0.092, 0.105, (x, 0.0, 0), p["pants"],
					 segments=14, jag_bottom=0.06, thickness=0.01, seed=11 + (0 if side == "left" else 1))
		parent_to(pants, hip)
		# 裤腿破洞露肤
		knee_hole = ellipsoid("knee_hole_" + side, 0.036, (x + (0.025 if side == "left" else -0.025), 0.075, 0.44), p["skin"], scale=(1.0, 0.25, 1.2), segments=10, rings=6)
		parent_to(knee_hole, hip)
	return root


# ---------------------------------------------------------------- 模型：鹿


def build_deer():
	"""鹿：圆润躯干 + 弯颈 + 分叉鹿角，四条腿枢轴 leg_0..leg_3。"""
	fur = tex_material("fur", (0.45, 0.36, 0.25), 0.95, 'fur', 0.22)
	fur_light = tex_material("fur_light", (0.58, 0.50, 0.38), 0.95, 'fur', 0.22)
	fur_dark = tex_material("fur_dark", (0.32, 0.25, 0.17), 0.95, 'fur', 0.22)
	hoof = tex_material("hoof", (0.11, 0.09, 0.08), 0.85, 'leather', 0.30)
	antler = tex_material("antler", (0.52, 0.47, 0.37), 0.8, 'bone', 0.35)
	eye = make_material("deer_eye", (0.06, 0.05, 0.04), 0.35)

	root = empty("ModelRoot", (0, 0, 0))

	# 躯干：沿 Y 放样的旋转体（胸厚、腰收、臀圆），避免多球拼接的接缝
	body = loft_y("body", [
		(-0.60, 0.075, 0.090, 0.78),
		(-0.52, 0.170, 0.190, 0.79),
		(-0.38, 0.230, 0.250, 0.79),
		(-0.18, 0.260, 0.280, 0.79),
		(0.04, 0.265, 0.285, 0.785),
		(0.24, 0.245, 0.265, 0.79),
		(0.40, 0.210, 0.235, 0.80),
		(0.52, 0.150, 0.180, 0.81),
		(0.58, 0.080, 0.110, 0.82),
	], fur, segments=20)
	parent_to(body, root)
	belly = ellipsoid("belly", 0.20, (0, -0.02, 0.66), fur_light, scale=(0.95, 1.75, 0.55), segments=18, rings=10)
	parent_to(belly, root)
	rump_patch = ellipsoid("rump_patch", 0.13, (0, -0.53, 0.80), fur_light, scale=(0.9, 0.45, 0.75), segments=14, rings=8)
	parent_to(rump_patch, root)

	# 颈：单段渐细圆柱，接头埋入躯干与头部，避免两段接缝
	neck = limb("neck", (0, 0.33, 0.90), (0, 0.63, 1.25), 0.118, 0.070, fur, segments=18)
	parent_to(neck, root)

	# 头 / 口鼻 / 眼 / 耳
	head = ellipsoid("head", 0.125, (0, 0.70, 1.295), fur, scale=(0.78, 1.25, 0.92), segments=18, rings=10)
	parent_to(head, root)
	snout = ellipsoid("snout", 0.055, (0, 0.855, 1.258), fur, scale=(0.85, 2.60, 0.78), segments=14, rings=8)
	parent_to(snout, root)
	nose = ellipsoid("nose", 0.030, (0, 0.965, 1.246), hoof, scale=(1.0, 0.8, 0.9), segments=12, rings=8)
	parent_to(nose, root)
	mouth_line = ellipsoid("mouth_line", 0.038, (0, 0.940, 1.220), fur_dark, scale=(0.9, 0.6, 0.14), segments=10, rings=6)
	parent_to(mouth_line, root)
	for side, sx in (("left", -1.0), ("right", 1.0)):
		deer_eye = ellipsoid("deer_eye_" + side, 0.024, (sx * 0.082, 0.745, 1.320), eye, scale=(1.0, 0.9, 1.05), segments=12, rings=8)
		parent_to(deer_eye, root)
		eye_rim = ellipsoid("eye_rim_" + side, 0.029, (sx * 0.082, 0.738, 1.320), fur_dark, scale=(1.0, 0.55, 1.05), segments=12, rings=8)
		parent_to(eye_rim, root)
		# 耳朵：窄长叶片，向外后方张开
		ear = ellipsoid("ear_" + side, 0.072, (sx * 0.105, 0.645, 1.395), fur, scale=(0.55, 0.28, 1.05), rot=(0.25, sx * 0.95, 0.0), segments=14, rings=8)
		parent_to(ear, root)
		ear_in = ellipsoid("ear_in_" + side, 0.048, (sx * 0.108, 0.668, 1.398), fur_light, scale=(0.50, 0.18, 1.00), rot=(0.25, sx * 0.95, 0.0), segments=12, rings=6)
		parent_to(ear_in, root)

	# 鹿角：主枝 + 两根分叉，平滑圆柱 + 球形关节
	for side, sx in (("left", -1.0), ("right", 1.0)):
		base = (sx * 0.045, 0.66, 1.38)
		mid = (sx * 0.10, 0.60, 1.53)
		top = (sx * 0.15, 0.52, 1.67)
		limb("antler_base_" + side, base, mid, 0.020, 0.015, antler, segments=10)
		parent_to(bpy.data.objects["antler_base_" + side], root)
		limb("antler_top_" + side, mid, top, 0.015, 0.010, antler, segments=10)
		parent_to(bpy.data.objects["antler_top_" + side], root)
		limb("antler_tine1_" + side, mid, (sx * 0.20, 0.70, 1.58), 0.011, 0.007, antler, segments=8)
		parent_to(bpy.data.objects["antler_tine1_" + side], root)
		limb("antler_tine2_" + side, (sx * 0.135, 0.56, 1.63), (sx * 0.23, 0.62, 1.74), 0.010, 0.006, antler, segments=8)
		parent_to(bpy.data.objects["antler_tine2_" + side], root)

	# 尾巴（上翘）
	tail = capsule_between("tail", (0, -0.56, 0.86), (0, -0.66, 0.98), 0.045, fur_light, scale_yz=(1.0, 0.9), segments=12, rings=8)
	parent_to(tail, root)

	# ---- 四条腿（枢轴 leg_0..leg_3）
	leg_defs = [
		("leg_0", -0.16, 0.38), ("leg_1", 0.16, 0.38),
		("leg_2", -0.16, -0.38), ("leg_3", 0.16, -0.38),
	]
	for name, lx, ly in leg_defs:
		pivot = empty(name, (lx, ly, 0.62))
		parent_to(pivot, root)
		# 大腿上端深埋进躯干，避免“腿是插上去的”接缝
		thigh = limb(name + "_thigh", (lx, ly, 0.80), (lx, ly, 0.31), 0.078, 0.040, fur)
		parent_to(thigh, pivot)
		knee = ellipsoid(name + "_knee", 0.036, (lx, ly, 0.30), fur_dark, scale=(1.0, 1.0, 0.95), segments=12, rings=8)
		parent_to(knee, pivot)
		shin = limb(name + "_shin", (lx, ly, 0.30), (lx, ly, 0.062), 0.038, 0.026, fur_dark)
		parent_to(shin, pivot)
		hoof_mesh = box(name + "_hoof", (0.078, 0.095, 0.062), (lx, ly + 0.008, 0.031), hoof, taper=(0.92, 0.88), bevel=0.012)
		parent_to(hoof_mesh, pivot)
	return root


# ---------------------------------------------------------------- 模型：石斧


def build_axe_stone():
	"""石斧：微弯木柄 + 皮绳握把 + 外扩刃部石斧头，原点在底部。"""
	wood = tex_material("wood", (0.40, 0.28, 0.16), 0.9, 'wood', 0.45)
	wood_dark = tex_material("wood_dark", (0.30, 0.20, 0.11), 0.92, 'wood', 0.45)
	stone = tex_material("stone", (0.31, 0.32, 0.34), 0.9, 'stone', 0.70)
	stone_edge = tex_material("stone_edge", (0.44, 0.45, 0.47), 0.8, 'stone', 0.60)
	stone_dark = tex_material("stone_dark", (0.22, 0.23, 0.25), 0.9, 'stone', 0.70)
	leather = tex_material("leather", (0.26, 0.18, 0.11), 0.92, 'leather', 0.30)

	root = empty("ModelRoot", (0, 0, 0))
	# 木柄（三段微弯，平滑）
	# 素木柄：单段渐细圆柱，无分段接缝
	cylinder("handle", 0.032, 0.025, 0.78, (0, 0, 0.39), wood, segments=18, smooth=True)
	parent_to(bpy.data.objects["handle"], root)
	# 柄尾（保持素木柄，不加握把花纹）
	pommel = ellipsoid("pommel", 0.036, (0, 0, 0.02), wood_dark, scale=(1.0, 1.0, 0.6), segments=14, rings=8)
	parent_to(pommel, root)

	# 斧头：根部收窄、刃部外扩（多段近似弧线）
	head = block_x("head", 0.010, 0.080, 0.030, 0.060, 0.028, 0.052, (0, 0, 0.655), stone, bevel=0.006)
	parent_to(head, root)
	cheek = block_x("cheek", 0.080, 0.190, 0.028, 0.052, 0.018, 0.082, (0, 0, 0.655), stone, bevel=0.006)
	parent_to(cheek, root)
	blade = block_x("blade", 0.190, 0.235, 0.018, 0.082, 0.010, 0.090, (0, 0, 0.655), stone, bevel=0.005)
	parent_to(blade, root)
	edge = block_x("edge", 0.235, 0.245, 0.010, 0.090, 0.003, 0.086, (0, 0, 0.655), stone_edge, bevel=0.0015)
	parent_to(edge, root)
	back = block_x("back", -0.020, 0.010, 0.030, 0.056, 0.032, 0.058, (0, 0, 0.655), stone, bevel=0.006)
	parent_to(back, root)
	# 皮绳捆扎（两圈 + 交叉绑带）
	for i, z in enumerate((0.625, 0.695)):
		bind = torus("bind_%d" % i, 0.040, 0.007, (0, 0, z), leather, major_seg=16, minor_seg=6)
		parent_to(bind, root)
	for side, ang in (("a", 0.6), ("b", -0.6)):
		strap = box("strap_" + side, (0.012, 0.09, 0.075), (0, 0, 0.66), leather, rot=(0, ang, 0), bevel=0.003)
		parent_to(strap, root)
	# 石面磨损点（深色凹坑，避免像铆钉）
	for i, (x, z, rz) in enumerate(((0.105, 0.638, 0.3), (0.155, 0.668, -0.2))):
		chip = ellipsoid("chip_%d" % i, 0.014, (x, 0.024, z), stone_dark, scale=(1.2, 0.18, 0.8), rot=(0, 0, rz), segments=10, rings=6)
		parent_to(chip, root)
	return root


# ---------------------------------------------------------------- 蒙皮角色（骨骼 + 连续网格）


def skin_mesh(name, points, edges, radii, material, subsurf=2):
	"""Skin 修改器 + 细分：生成四肢与躯干相连的连续有机网格。"""
	me = bpy.data.meshes.new(name)
	me.from_pydata(points, edges, [])
	me.update()
	ob = bpy.data.objects.new(name, me)
	bpy.context.scene.collection.objects.link(ob)
	mod = ob.modifiers.new("Skin", 'SKIN')
	mod.use_smooth_shade = True
	for i, r in enumerate(radii):
		sv = me.skin_vertices[0].data[i]
		sv.radius = (r, r)
	me.skin_vertices[0].data[0].use_root = True
	sub = ob.modifiers.new("Subsurf", 'SUBSURF')
	sub.levels = subsurf
	sub.render_levels = subsurf
	me.materials.append(material)
	bpy.context.view_layer.objects.active = ob
	bpy.ops.object.modifier_apply(modifier="Skin")
	bpy.ops.object.modifier_apply(modifier="Subsurf")
	for poly in ob.data.polygons:
		poly.use_smooth = True
	return ob


def build_armature(name, bone_defs):
	arm_data = bpy.data.armatures.new(name)
	arm = bpy.data.objects.new(name, arm_data)
	bpy.context.scene.collection.objects.link(arm)
	bpy.context.view_layer.objects.active = arm
	arm.select_set(True)
	bpy.ops.object.mode_set(mode='EDIT')
	for bname, head, tail, parent in bone_defs:
		eb = arm_data.edit_bones.new(bname)
		eb.head = head
		eb.tail = tail
		if parent:
			eb.parent = arm_data.edit_bones[parent]
			eb.use_connect = False
	bpy.ops.object.mode_set(mode='OBJECT')
	return arm


def bind_armature(mesh_ob, arm):
	bpy.ops.object.select_all(action='DESELECT')
	mesh_ob.select_set(True)
	arm.select_set(True)
	bpy.context.view_layer.objects.active = arm
	bpy.ops.object.parent_set(type='ARMATURE_AUTO')


def bone_parent(child, arm, bone_name):
	bpy.context.view_layer.update()
	world = child.matrix_world.copy()
	child.parent = arm
	child.parent_type = 'BONE'
	child.parent_bone = bone_name
	child.matrix_world = world
	bpy.context.view_layer.update()


def make_action(arm, name, keys):
	"""keys: [(frame, bone_name, (rx, ry, rz))]"""
	arm.animation_data_create()
	act = bpy.data.actions.new(name)
	arm.animation_data.action = act
	for frame, bname, euler in keys:
		pb = arm.pose.bones[bname]
		pb.rotation_mode = 'XYZ'
		pb.rotation_euler = euler
		pb.keyframe_insert(data_path="rotation_euler", frame=frame)
	act.use_fake_user = True
	return act


def build_zombie_skinned_legacy():
	"""蒙皮丧尸（旧版积木骨架，保留作对照）。"""
	p = palette_zombie()
	root = empty("ModelRoot", (0, 0, 0))

	# 关节坐标（与骨骼一致）
	P = {
		"pelvis": (0, 0.0, 0.93),
		"spine": (0, 0.01, 1.12),
		"chest": (0, 0.02, 1.30),
		"neck": (0, 0.04, 1.48),
		"head": (0, 0.05, 1.62),
		"shoulder_r": (0.18, 0.02, 1.38),
		"elbow_r": (0.25, 0.02, 1.09),
		"wrist_r": (0.25, 0.04, 0.80),
		"hand_r": (0.25, 0.05, 0.68),
		"shoulder_l": (-0.18, 0.02, 1.38),
		"elbow_l": (-0.25, 0.02, 1.09),
		"wrist_l": (-0.25, 0.04, 0.80),
		"hand_l": (-0.25, 0.05, 0.68),
		"hip_r": (0.10, 0.0, 0.88),
		"knee_r": (0.11, 0.005, 0.48),
		"ankle_r": (0.11, 0.02, 0.10),
		"toe_r": (0.11, 0.12, 0.05),
		"hip_l": (-0.10, 0.0, 0.88),
		"knee_l": (-0.11, 0.005, 0.48),
		"ankle_l": (-0.11, 0.02, 0.10),
		"toe_l": (-0.11, 0.12, 0.05),
	}
	order = ["pelvis", "spine", "chest", "neck", "head",
			 "hip_r", "knee_r", "ankle_r", "toe_r",
			 "hip_l", "knee_l", "ankle_l", "toe_l"]
	points = [P[k] for k in order]
	edges = [(0, 1), (1, 2), (2, 3), (3, 4),
			 (0, 5), (5, 6), (6, 7), (7, 8),
			 (0, 9), (9, 10), (10, 11), (11, 12)]
	radii = [0.145, 0.14, 0.170, 0.065, 0.085,
			 0.09, 0.068, 0.050, 0.045,
			 0.09, 0.068, 0.050, 0.045]

	body = skin_mesh("body", points, edges, radii, p["skin"], subsurf=2)
	for poly in body.data.polygons:
		c = poly.center
		if abs(c.x) > 0.23 and c.z > 0.6:
			poly.material_index = 2  # 手臂裸露皮肤
		elif c.z < 0.88:
			poly.material_index = 1  # 裤子
		elif c.z <= 1.44:
			poly.material_index = 0  # 上衣
		else:
			poly.material_index = 2  # 颈部皮肤
	# 材质槽：0 衣服 / 1 裤子 / 2 皮肤
	body.data.materials.clear()
	body.data.materials.append(p["cloth"])
	body.data.materials.append(p["pants"])
	body.data.materials.append(p["skin"])

	# 骨架
	bones = [
		("spine", P["pelvis"], P["spine"], None),
		("chest", P["spine"], P["chest"], "spine"),
		("neck", P["chest"], P["neck"], "chest"),
		("head", P["neck"], (0, 0.06, 1.78), "neck"),
		("upper_arm.R", P["shoulder_r"], P["elbow_r"], "chest"),
		("forearm.R", P["elbow_r"], P["wrist_r"], "upper_arm.R"),
		("hand.R", P["wrist_r"], P["hand_r"], "forearm.R"),
		("upper_arm.L", P["shoulder_l"], P["elbow_l"], "chest"),
		("forearm.L", P["elbow_l"], P["wrist_l"], "upper_arm.L"),
		("hand.L", P["wrist_l"], P["hand_l"], "forearm.L"),
		("thigh.R", P["hip_r"], P["knee_r"], "spine"),
		("shin.R", P["knee_r"], P["ankle_r"], "thigh.R"),
		("foot.R", P["ankle_r"], P["toe_r"], "shin.R"),
		("thigh.L", P["hip_l"], P["knee_l"], "spine"),
		("shin.L", P["knee_l"], P["ankle_l"], "thigh.L"),
		("foot.L", P["ankle_l"], P["toe_l"], "shin.L"),
	]
	arm = build_armature("Rig", bones)
	bind_armature(body, arm)

	# 独立手臂（骨骼驱动，避免 Skin 合并出蹼状腋下）
	for side, sx in (("L", -1.0), ("R", 1.0)):
		key = side.lower()
		sh_pt = P["shoulder_" + key]
		el_pt = P["elbow_" + key]
		wr_pt = P["wrist_" + key]
		hd_pt = P["hand_" + key]
		shoulder = ellipsoid("shoulder_" + side, 0.070, sh_pt, p["skin"], scale=(1.0, 1.0, 0.92), segments=16, rings=10)
		bone_parent(shoulder, arm, "upper_arm." + side)
		upper = limb("upper_arm_" + side, sh_pt, el_pt, 0.065, 0.052, p["skin"], segments=16)
		bone_parent(upper, arm, "upper_arm." + side)
		sleeve = tube("sleeve_" + side, el_pt[2] + 0.03, sh_pt[2] + 0.02, 0.085, 0.092,
					  (sx * 0.20, 0.02, 0), p["cloth"], segments=14, jag_bottom=0.05, thickness=0.008, seed=3)
		bone_parent(sleeve, arm, "upper_arm." + side)
		elbow = ellipsoid("elbow_" + side, 0.056, el_pt, p["skin"], scale=(1.0, 1.0, 0.95), segments=14, rings=8)
		bone_parent(elbow, arm, "forearm." + side)
		fore = limb("forearm_" + side, el_pt, wr_pt, 0.052, 0.042, p["skin"], segments=16)
		bone_parent(fore, arm, "forearm." + side)
		wrap = tube("wrist_wrap_" + side, wr_pt[2] - 0.045, wr_pt[2] + 0.015, 0.048, 0.048,
					(sx * 0.25, 0.035, 0), p["cloth_dark"], segments=12, jag_bottom=0.012, thickness=0.006, seed=5)
		bone_parent(wrap, arm, "forearm." + side)
		hand = ellipsoid("hand_" + side, 0.052, (hd_pt[0], hd_pt[1], (wr_pt[2] + hd_pt[2]) * 0.5), p["skin_dark"],
						 scale=(1.0, 1.15, 1.2), segments=14, rings=8)
		bone_parent(hand, arm, "hand." + side)
		for f in range(3):
			fx = sx * 0.25 + (f - 1) * 0.028
			finger = capsule_between("finger_%s_%d" % (side, f), (fx, 0.06, 0.655), (fx, 0.085, 0.605), 0.017,
									 p["skin_dark"], segments=8, rings=6)
			bone_parent(finger, arm, "hand." + side)

	# 头部（雕刻网格，挂到 head 骨骼）
	head = sculpted_head("head", p["skin"], (0, 0.055, 1.665), (0.150, 0.160, 0.180), (-0.12, 0, 0))
	bone_parent(head, arm, "head")
	hair = ellipsoid("hair", 0.150, (0, 0.02, 1.775), p["hair"], scale=(1.02, 1.04, 0.55), segments=18, rings=10)
	parent_to(hair, head)
	for side, sx in (("left", -1.0), ("right", 1.0)):
		ear = ellipsoid("ear_" + side, 0.03, (sx * 0.144, 0.02, 1.645), p["skin_dark"], scale=(0.22, 0.75, 1.0), segments=10, rings=6)
		parent_to(ear, head)
		eye_dark = ellipsoid("eye_dark_" + side, 0.032, (sx * 0.054, 0.186, 1.698), p["cloth_dark"], scale=(1.0, 0.22, 0.75), segments=12, rings=6)
		parent_to(eye_dark, head)
		eye = ellipsoid("eye_" + side, 0.016, (sx * 0.054, 0.196, 1.698), p["eye"], scale=(1.0, 0.55, 1.0), segments=12, rings=6)
		parent_to(eye, head)
	mouth = ellipsoid("mouth", 0.055, (0, 0.202, 1.605), p["cloth_dark"], scale=(1.0, 0.10, 0.18), segments=14, rings=6)
	parent_to(mouth, head)
	for i, dx in enumerate((-0.028, 0.028)):
		tooth = box("tooth_%d" % i, (0.012, 0.008, 0.020), (dx, 0.207, 1.602), p["bone"], bevel=0.001)
		parent_to(tooth, head)
	scalp = ellipsoid("scalp_wound", 0.045, (-0.035, 0.01, 1.83), p["wound"], scale=(1.0, 0.75, 0.10), segments=12, rings=8, rot=(-0.12, 0, 0.1))
	parent_to(scalp, head)

	# 靴子
	for side, sx in (("left", -1.0), ("right", 1.0)):
		boot = ellipsoid("boot_" + side, 0.062, (sx * 0.11, 0.015, 0.085), p["shoe"], scale=(1.0, 1.1, 1.15), segments=14, rings=8)
		bone_parent(boot, arm, "foot." + ("L" if sx < 0 else "R"))
		cuff = cylinder("boot_cuff_" + side, 0.075, 0.080, 0.16, (sx * 0.11, 0.01, 0.13), p["shoe"], segments=14, smooth=True)
		bone_parent(cuff, arm, "foot." + ("L" if sx < 0 else "R"))

	# 腰带 / 破布条
	belt = torus("belt", 0.185, 0.024, (0, 0.01, 0.93), p["leather"], rot=(0, 0, 0), major_seg=18, minor_seg=6)
	bone_parent(belt, arm, "spine")
	buckle = box("buckle", (0.055, 0.02, 0.045), (0, 0.195, 0.93), p["bone"], bevel=0.006)
	bone_parent(buckle, arm, "spine")
	for i, (sx, ang) in enumerate(((-0.09, 0.25), (0.0, -0.15), (0.10, 0.1))):
		rag = box("rag_%d" % i, (0.075, 0.02, 0.12), (sx, 0.16, 0.86), p["cloth_dark"], rot=(0.1, ang, 0.05), bevel=0.006)
		bone_parent(rag, arm, "spine")

	# 动画
	make_action(arm, "idle", [
		(1, "chest", (0.0, 0.0, 0.0)),
		(30, "chest", (0.03, 0.0, 0.0)),
		(60, "chest", (0.0, 0.0, 0.0)),
		(1, "upper_arm.R", (0.05, 0.0, 0.0)),
		(30, "upper_arm.R", (0.09, 0.0, 0.0)),
		(60, "upper_arm.R", (0.05, 0.0, 0.0)),
		(1, "upper_arm.L", (0.05, 0.0, 0.0)),
		(30, "upper_arm.L", (0.09, 0.0, 0.0)),
		(60, "upper_arm.L", (0.05, 0.0, 0.0)),
	])
	make_action(arm, "walk", [
		(1, "thigh.R", (0.35, 0.0, 0.0)), (13, "thigh.R", (-0.35, 0.0, 0.0)), (25, "thigh.R", (0.35, 0.0, 0.0)),
		(1, "thigh.L", (-0.35, 0.0, 0.0)), (13, "thigh.L", (0.35, 0.0, 0.0)), (25, "thigh.L", (-0.35, 0.0, 0.0)),
		(1, "shin.R", (0.22, 0.0, 0.0)), (13, "shin.R", (0.0, 0.0, 0.0)), (25, "shin.R", (0.22, 0.0, 0.0)),
		(1, "shin.L", (0.0, 0.0, 0.0)), (13, "shin.L", (0.22, 0.0, 0.0)), (25, "shin.L", (0.0, 0.0, 0.0)),
		(1, "upper_arm.R", (-0.30, 0.0, 0.0)), (13, "upper_arm.R", (0.30, 0.0, 0.0)), (25, "upper_arm.R", (-0.30, 0.0, 0.0)),
		(1, "upper_arm.L", (0.30, 0.0, 0.0)), (13, "upper_arm.L", (-0.30, 0.0, 0.0)), (25, "upper_arm.L", (0.30, 0.0, 0.0)),
	])
	make_action(arm, "attack", [
		(1, "upper_arm.R", (0.0, 0.0, 0.0)),
		(6, "upper_arm.R", (-1.5, 0.0, 0.0)),
		(12, "upper_arm.R", (0.9, 0.0, 0.0)),
		(19, "upper_arm.R", (0.0, 0.0, 0.0)),
		(1, "forearm.R", (0.0, 0.0, 0.0)),
		(6, "forearm.R", (-0.9, 0.0, 0.0)),
		(12, "forearm.R", (-0.2, 0.0, 0.0)),
		(19, "forearm.R", (0.0, 0.0, 0.0)),
	])
	arm.animation_data.action = None

	parent_to(arm, root)
	return root




# ---------------------------------------------------------------- 模型：丧尸（V2 蒙皮）


def build_zombie_skinned(style=None):
	"""蒙皮丧尸 V2：连续四肢 + 分层衣装（撕裂衬衫/破裤/靴）+ 雕刻面部。

	style 用于派生变体：配色、体型缩放、装甲/浮肿/脓包/裂口等附加件。
	"""
	st = style or {}
	skin_c = st.get("skin", (0.42, 0.47, 0.36))
	skin_dark_c = st.get("skin_dark", (0.33, 0.37, 0.28))
	shirt_c = st.get("shirt", (0.31, 0.29, 0.25))
	shirt_dark_c = st.get("shirt_dark", (0.21, 0.20, 0.17))
	pants_c = st.get("pants", (0.27, 0.26, 0.23))
	shoe_c = st.get("shoe", (0.11, 0.10, 0.09))
	leather_c = st.get("leather", (0.25, 0.18, 0.12))
	hair_c = st.get("hair", (0.12, 0.13, 0.10))
	wound_c = st.get("wound", (0.33, 0.08, 0.06))
	bone_c = st.get("bone", (0.78, 0.75, 0.64))
	eye_c = st.get("eye", (0.85, 0.95, 0.55))
	tex_size = int(st.get("tex_size", 160))
	add_armor = bool(st.get("armor", False))
	belly = float(st.get("belly", 0.0))
	pustules = int(st.get("pustules", 0))
	jaw_open = bool(st.get("jaw_open", False))
	hair_style = int(st.get("hair_style", 1))
	extra_scale = st.get("scale", (1.0, 1.0, 1.0))

	m_skin = tex_material("z_skin", skin_c, 0.88, 'skin', 0.22, tex_size)
	m_skin_dark = tex_material("z_skin_dark", skin_dark_c, 0.88, 'skin', 0.22, tex_size)
	m_shirt = tex_material("z_shirt", shirt_c, 0.97, 'cloth', 0.30, tex_size)
	m_shirt_dark = tex_material("z_shirt_dark", shirt_dark_c, 0.97, 'cloth', 0.30, tex_size)
	m_pants = tex_material("z_pants", pants_c, 0.97, 'cloth', 0.30, tex_size)
	m_shoe = tex_material("z_shoe", shoe_c, 0.90, 'leather', 0.28, tex_size)
	m_leather = tex_material("z_leather", leather_c, 0.90, 'leather', 0.28, tex_size)
	m_hair = tex_material("z_hair", hair_c, 1.0, 'hair', 0.25, tex_size)
	m_wound = tex_material("z_wound", wound_c, 0.85, 'leather', 0.25, tex_size)
	m_bone = tex_material("z_bone", bone_c, 0.85, 'bone', 0.30, tex_size)
	m_eye = make_material("z_eye", eye_c, 0.5, emission=(eye_c[0] * 0.85, eye_c[1] * 0.9, eye_c[2] * 0.7), emission_strength=2.2)

	root = empty("ModelRoot", (0, 0, 0))

	# 关节坐标：含前倾驼背与轻微左右不对称
	P = {
		"pelvis": (0, 0.0, 0.95),
		"spine": (0, 0.015, 1.13),
		"chest": (0, 0.045, 1.31),
		"neck": (0, 0.105, 1.48),
		"shoulder_r": (0.185, 0.05, 1.37),
		"elbow_r": (0.262, 0.085, 1.08),
		"wrist_r": (0.272, 0.145, 0.82),
		"hand_r": (0.276, 0.175, 0.70),
		"shoulder_l": (-0.185, 0.05, 1.35),
		"elbow_l": (-0.265, 0.075, 1.08),
		"wrist_l": (-0.275, 0.13, 0.82),
		"hand_l": (-0.278, 0.165, 0.70),
		"hip_r": (0.10, 0.0, 0.90),
		"knee_r": (0.105, 0.02, 0.50),
		"ankle_r": (0.105, 0.005, 0.12),
		"toe_r": (0.105, 0.14, 0.05),
		"hip_l": (-0.10, 0.0, 0.90),
		"knee_l": (-0.105, -0.015, 0.50),
		"ankle_l": (-0.105, -0.03, 0.12),
		"toe_l": (-0.105, 0.10, 0.05),
	}

	# 底层躯体（皮肤）：躯干 + 双腿，作为衣装下的连续基体
	order = ["pelvis", "spine", "chest", "neck",
			 "hip_r", "knee_r", "ankle_r", "toe_r",
			 "hip_l", "knee_l", "ankle_l", "toe_l"]
	points = [P[k] for k in order]
	edges = [(0, 1), (1, 2), (2, 3),
			 (0, 4), (4, 5), (5, 6), (6, 7),
			 (0, 8), (8, 9), (9, 10), (10, 11)]
	radii = [0.135, 0.120, 0.140, 0.060,
			 0.085, 0.068, 0.048, 0.040,
			 0.085, 0.068, 0.048, 0.040]
	body = skin_mesh("body", points, edges, radii, m_skin, subsurf=2)
	add_vcol(body, skin_c, 0.16, dirt=0.18, seed=41, z_min=0.0, z_max=1.7)

	# 骨架
	bones = [
		("spine", P["pelvis"], P["spine"], None),
		("chest", P["spine"], P["chest"], "spine"),
		("neck", P["chest"], P["neck"], "chest"),
		("head", P["neck"], (0, 0.13, 1.78), "neck"),
		("upper_arm.R", P["shoulder_r"], P["elbow_r"], "chest"),
		("forearm.R", P["elbow_r"], P["wrist_r"], "upper_arm.R"),
		("hand.R", P["wrist_r"], P["hand_r"], "forearm.R"),
		("upper_arm.L", P["shoulder_l"], P["elbow_l"], "chest"),
		("forearm.L", P["elbow_l"], P["wrist_l"], "upper_arm.L"),
		("hand.L", P["wrist_l"], P["hand_l"], "forearm.L"),
		("thigh.R", P["hip_r"], P["knee_r"], "spine"),
		("shin.R", P["knee_r"], P["ankle_r"], "thigh.R"),
		("foot.R", P["ankle_r"], P["toe_r"], "shin.R"),
		("thigh.L", P["hip_l"], P["knee_l"], "spine"),
		("shin.L", P["knee_l"], P["ankle_l"], "thigh.L"),
		("foot.L", P["ankle_l"], P["toe_l"], "shin.L"),
	]
	arm = build_armature("Rig", bones)
	bind_armature(body, arm)

	# ---- 衬衫：放样衣身 + 撕裂下摆 + 加厚
	shirt = loft_z("shirt", [
		(0.96, 0.190, 0.148, 0.0),
		(1.06, 0.176, 0.142, 0.01),
		(1.16, 0.176, 0.152, 0.02),
		(1.28, 0.205, 0.172, 0.038),
		(1.38, 0.188, 0.158, 0.05),
		(1.45, 0.140, 0.120, 0.065),
		(1.50, 0.098, 0.090, 0.082),
	], m_shirt, segments=22)
	jag_bottom(shirt, 0.06, seed=11, radial=0.03)
	_add_solidify(shirt, 0.012)
	_set_smooth(shirt, True)
	add_vcol(shirt, shirt_c, 0.09, dirt=0.30, seed=12, z_min=0.96, z_max=1.5)
	weight_by_z(shirt, arm, [
		(0.96, {"spine": 1.0}),
		(1.10, {"spine": 0.65, "chest": 0.35}),
		(1.26, {"spine": 0.15, "chest": 0.85}),
		(1.38, {"chest": 1.0}),
		(1.50, {"chest": 0.65, "neck": 0.35}),
	])
	collar = tube("collar", 1.43, 1.51, 0.092, 0.086, (0, 0.09, 0), m_shirt,
				  segments=18, jag_top=0.035, thickness=0.008, seed=14)
	add_vcol(collar, shirt_c, 0.08, seed=15, z_min=1.43, z_max=1.51)
	bone_parent(collar, arm, "chest")

	# ---- 裤子：两条撕边裤腿（按高度蒙皮到大腿/小腿）
	for side, sx in (("left", -1.0), ("right", 1.0)):
		k = "thigh." + ("L" if sx < 0 else "R")
		s = "shin." + ("L" if sx < 0 else "R")
		pl = tube("pants_" + side, 0.22, 0.99, 0.064, 0.100, (sx * 0.103, 0.005, 0), m_pants,
				  segments=18, jag_bottom=0.035, thickness=0.010, seed=21 if sx < 0 else 22)
		add_vcol(pl, pants_c, 0.09, dirt=0.28, seed=23 if sx < 0 else 24, z_min=0.22, z_max=0.99)
		weight_by_z(pl, arm, [
			(0.22, {s: 1.0}),
			(0.42, {s: 0.7, k: 0.3}),
			(0.56, {k: 1.0}),
			(0.99, {k: 1.0}),
		])

	# ---- 靴子
	for side, sx in (("left", -1.0), ("right", 1.0)):
		bn = "foot." + ("L" if sx < 0 else "R")
		ay = -0.03 if sx < 0 else 0.005
		sole = ellipsoid("sole_" + side, 0.070, (sx * 0.105, ay + 0.030, 0.020), m_shoe,
						 scale=(0.85, 1.45, 0.22), segments=14, rings=8)
		add_vcol(sole, shoe_c, 0.06, seed=31, z_min=0.0, z_max=0.04)
		bone_parent(sole, arm, bn)
		boot = ellipsoid("boot_" + side, 0.078, (sx * 0.105, ay + 0.030, 0.082), m_shoe,
						 scale=(0.90, 1.45, 1.10), segments=16, rings=10)
		add_vcol(boot, shoe_c, 0.07, seed=32, z_min=0.0, z_max=0.15)
		bone_parent(boot, arm, bn)
		heel = ellipsoid("heel_" + side, 0.048, (sx * 0.105, ay - 0.040, 0.060), m_shoe,
						 scale=(0.85, 0.75, 0.90), segments=14, rings=8)
		add_vcol(heel, shoe_c, 0.05, seed=33, z_min=0.0, z_max=0.12)
		bone_parent(heel, arm, bn)
		cuff = tube("boot_cuff_" + side, 0.14, 0.30, 0.082, 0.090, (sx * 0.105, ay + 0.01, 0), m_shoe,
					segments=16, jag_top=0.03, thickness=0.009, seed=34 if sx < 0 else 35)
		add_vcol(cuff, shoe_c, 0.07, dirt=0.25, seed=36, z_min=0.14, z_max=0.30)
		bone_parent(cuff, arm, bn)

	# ---- 手臂：肩布团 + 皮肤上臂 + 撕裂短袖 + 前臂/手
	for side, sx in (("L", -1.0), ("R", 1.0)):
		key = side.lower()
		sh = Vector(P["shoulder_" + key])
		el = Vector(P["elbow_" + key])
		wr = Vector(P["wrist_" + key])
		hd = Vector(P["hand_" + key])
		ua = "upper_arm." + side
		fa = "forearm." + side
		hb = "hand." + side

		upper = limb("upper_arm_" + side, sh, el, 0.060, 0.050, m_skin, segments=16)
		add_vcol(upper, skin_c, 0.09, seed=52, z_min=el.z, z_max=sh.z)
		bone_parent(upper, arm, ua)
		sleeve = capsule_between("sleeve_" + side, sh, sh.lerp(el, 0.62), 0.092, m_shirt,
								 scale_yz=(1.0, 0.96), segments=18, rings=10)
		add_vcol(sleeve, shirt_c, 0.08, seed=55, z_min=el.z, z_max=sh.z + 0.03)
		bone_parent(sleeve, arm, ua)
		elbow = ellipsoid("elbow_" + side, 0.052, el, m_skin_dark, scale=(1.0, 1.0, 0.95), segments=14, rings=8)
		add_vcol(elbow, skin_dark_c, 0.08, seed=56, z_min=el.z - 0.05, z_max=el.z + 0.05)
		bone_parent(elbow, arm, fa)
		fore = limb("forearm_" + side, el, wr, 0.050, 0.040, m_skin, segments=16)
		add_vcol(fore, skin_c, 0.09, seed=57, z_min=wr.z, z_max=el.z)
		bone_parent(fore, arm, fa)
		wrap = tube("wrist_wrap_" + side, wr.z - 0.05, wr.z + 0.02, 0.047, 0.046, (wr.x, wr.y, 0),
					m_shirt_dark, segments=14, jag_bottom=0.015, thickness=0.006, seed=58)
		add_vcol(wrap, shirt_dark_c, 0.10, seed=59, z_min=wr.z - 0.05, z_max=wr.z + 0.02)
		bone_parent(wrap, arm, fa)
		palm = ellipsoid("palm_" + side, 0.055, (hd.x, hd.y - 0.01, (wr.z + hd.z) * 0.5), m_skin_dark,
						 scale=(0.78, 1.05, 1.45), segments=14, rings=8)
		add_vcol(palm, skin_dark_c, 0.09, seed=60, z_min=hd.z - 0.05, z_max=wr.z)
		bone_parent(palm, arm, hb)
		for f in range(4):
			fx = hd.x + (f - 1.5) * 0.021
			finger = capsule_between("finger_%s_%d" % (side, f),
									 (fx, hd.y + 0.005, hd.z),
									 (fx + sx * 0.004, hd.y + 0.034, hd.z - 0.095),
									 0.0155, m_skin_dark, segments=8, rings=6)
			add_vcol(finger, skin_dark_c, 0.08, seed=61 + f, z_min=hd.z - 0.09, z_max=hd.z)
			bone_parent(finger, arm, hb)
		thumb = capsule_between("thumb_" + side, (hd.x - sx * 0.045, hd.y - 0.02, hd.z + 0.035),
								(hd.x - sx * 0.06, hd.y + 0.01, hd.z - 0.015), 0.0135, m_skin_dark)
		add_vcol(thumb, skin_dark_c, 0.08, seed=65, z_min=hd.z - 0.02, z_max=hd.z + 0.04)
		bone_parent(thumb, arm, hb)
		for i in range(2):
			rag = box("sleeve_rag_%s_%d" % (side, i), (0.03, 0.008, 0.09),
					  (sx * (0.225 + i * 0.02), 0.075, el.z + 0.055), m_shirt_dark,
					  rot=(0.05, 0.12, 0), bevel=0.002)
			add_vcol(rag, shirt_dark_c, 0.12, seed=70 + i, z_min=el.z, z_max=el.z + 0.1)
			bone_parent(rag, arm, ua)

	# ---- 头部：雕刻颅面（真实头身比）+ 顶点色凹陷眼窝/口腔 + 发帽
	head = sculpted_head("head", m_skin, (0, 0.115, 1.625), (0.108, 0.128, 0.138), (-0.14, 0, 0))
	add_vcol(head, skin_c, 0.12, dirt=0.10, seed=81, z_min=1.44, z_max=1.82)
	paint_face(head, [
		Vector((0.36, 0.90, 0.16)).normalized(),
		Vector((-0.36, 0.90, 0.16)).normalized(),
	])
	bone_parent(head, arm, "head")

	for side, sx in (("left", -1.0), ("right", 1.0)):
		socket = ellipsoid("socket_" + side, 0.033, (sx * 0.041, 0.216, 1.651), m_shirt_dark,
						   scale=(1.00, 0.36, 0.64), segments=16, rings=8)
		add_vcol(socket, (0.11, 0.11, 0.10), 0.05, seed=82, z_min=1.6, z_max=1.7)
		parent_to(socket, head)
		eye = ellipsoid("eye_" + side, 0.0075, (sx * 0.041, 0.228, 1.650), m_eye,
						scale=(1.0, 0.6, 1.0), segments=12, rings=8)
		parent_to(eye, head)
		ear = ellipsoid("ear_" + side, 0.027, (sx * 0.108, 0.10, 1.638), m_skin,
						scale=(0.26, 0.72, 1.0), segments=12, rings=8)
		add_vcol(ear, skin_c, 0.08, seed=84, z_min=1.6, z_max=1.7)
		parent_to(ear, head)

	nos = ellipsoid("nose", 0.016, (0, 0.224, 1.622), m_skin,
					scale=(0.80, 1.0, 1.20), segments=12, rings=8)
	add_vcol(nos, skin_dark_c, 0.10, seed=85, z_min=1.59, z_max=1.67)
	parent_to(nos, head)
	for i, dx in enumerate((-0.020, -0.007, 0.007, 0.020)):
		tooth = box("tooth_up_%d" % i, (0.009, 0.006, 0.013), (dx, 0.225, 1.573), m_bone, bevel=0.001)
		add_vcol(tooth, bone_c, 0.05, seed=87 + i, z_min=1.55, z_max=1.6)
		parent_to(tooth, head)
	for i, dx in enumerate((-0.014, 0.0, 0.014)):
		tooth = box("tooth_dn_%d" % i, (0.008, 0.006, 0.010), (dx, 0.222, 1.561), m_bone, bevel=0.001)
		add_vcol(tooth, bone_c, 0.05, seed=91 + i, z_min=1.55, z_max=1.6)
		parent_to(tooth, head)

	if hair_style > 0:
		hair = hair_cap("hair_cap", m_hair, (0, 0.115, 1.625), (0.111, 0.131, 0.142), (-0.14, 0, 0), seed=7)
		add_vcol(hair, hair_c, 0.10, seed=95, z_min=1.7, z_max=1.86)
		parent_to(hair, head)
		for i, (loc, r, sc, rot) in enumerate((
			((0.022, 0.095, 1.722), 0.035, (1.0, 0.7, 0.5), (0.2, 0.1, 0.3)),
			((-0.034, 0.090, 1.716), 0.030, (0.9, 0.7, 0.5), (0.15, -0.2, 0.1)),
		)):
			tuft = ellipsoid("hair_tuft_%d" % i, r, loc, m_hair, scale=sc, rot=rot, segments=12, rings=8)
			add_vcol(tuft, hair_c, 0.10, seed=96 + i, z_min=1.78, z_max=1.86)
			parent_to(tuft, head)
	scalp = ellipsoid("scalp_wound", 0.030, (-0.082, 0.128, 1.700), m_wound,
					  scale=(0.7, 0.9, 0.35), rot=(0.1, -0.5, 0.2), segments=14, rings=8)
	add_vcol(scalp, wound_c, 0.06, seed=101, z_min=1.7, z_max=1.78)
	parent_to(scalp, head)

	# ---- 腰带 / 破布条 / 胸口撕裂伤
	belt = torus("belt", 0.196, 0.022, (0, 0.02, 0.972), m_leather, major_seg=20, minor_seg=6)
	add_vcol(belt, leather_c, 0.08, seed=102, z_min=0.94, z_max=1.0)
	bone_parent(belt, arm, "spine")
	buckle = box("buckle", (0.052, 0.018, 0.042), (0, 0.176, 0.972), m_bone, bevel=0.006)
	add_vcol(buckle, bone_c, 0.05, seed=103, z_min=0.9, z_max=1.0)
	bone_parent(buckle, arm, "spine")
	for i, (dx, ang) in enumerate(((-0.075, 0.22), (0.0, -0.12), (0.08, 0.1))):
		rag = box("rag_%d" % i, (0.06, 0.014, 0.16), (dx, 0.148, 0.885), m_shirt_dark,
				  rot=(0.08, ang, 0.04), bevel=0.004)
		add_vcol(rag, shirt_dark_c, 0.12, seed=104 + i, z_min=0.8, z_max=0.97)
		bone_parent(rag, arm, "spine")
	tear = ellipsoid("chest_tear", 0.052, (0.055, 0.205, 1.245), m_wound,
					 scale=(1.15, 0.18, 1.35), segments=14, rings=8, rot=(0, 0, 0.25))
	add_vcol(tear, wound_c, 0.06, seed=107, z_min=1.15, z_max=1.32)
	bone_parent(tear, arm, "chest")

	# ---- 变体附加件：浮肿 / 装甲 / 脓包 / 裂口
	if extra_scale != (1.0, 1.0, 1.0):
		root.scale = Vector(extra_scale)
	if belly > 0.0:
		gut = ellipsoid("gut", 0.10 + 0.10 * belly, (0, 0.13, 1.01), m_shirt,
						scale=(1.05 + 0.35 * belly, 0.95, 0.95), segments=20, rings=12)
		bone_parent(gut, arm, "spine")
	if add_armor:
		m_metal = make_material("z_metal", (0.30, 0.31, 0.33), 0.42, metallic=0.75)
		plate = box("chest_plate", (0.30, 0.07, 0.30), (0, 0.195, 1.23), m_metal,
					bevel=0.012, bevel_segments=3, smooth=True)
		bone_parent(plate, arm, "chest")
		for side, sx in (("L", -1.0), ("R", 1.0)):
			pad = ellipsoid("pauldron_" + side, 0.105, (sx * 0.205, 0.03, 1.40), m_metal,
							scale=(1.05, 1.0, 0.72), segments=16, rings=10)
			bone_parent(pad, arm, "upper_arm." + side)
		helm = ellipsoid("helm", 0.117, (0, 0.10, 1.695), m_metal,
						 scale=(1.0, 1.05, 0.98), segments=20, rings=12)
		bone_parent(helm, arm, "head")
	if pustules > 0:
		m_pus = make_material("z_pus", (0.52, 0.70, 0.12), 0.55,
							  emission=(0.32, 0.52, 0.05), emission_strength=1.2)
		rnd = random.Random(9)
		for i in range(pustules):
			px = (rnd.random() - 0.5) * 0.26
			pz = 1.02 + rnd.random() * 0.34
			py = 0.19 if rnd.random() > 0.35 else -0.16
			pb = ellipsoid("pustule_%d" % i, 0.022 + rnd.random() * 0.022,
						   (px, py, pz), m_pus, segments=12, rings=8)
			bone_parent(pb, arm, "chest")
	if jaw_open:
		m_mouth = make_material("z_mouth", (0.10, 0.04, 0.04), 0.9)
		cav = ellipsoid("mouth_cavity", 0.052, (0, 0.218, 1.582), m_mouth,
						scale=(1.0, 0.42, 1.05), segments=16, rings=10)
		parent_to(cav, head)

	# ---- 动画
	make_action(arm, "idle", [
		(1, "chest", (0.0, 0.0, 0.0)),
		(30, "chest", (0.035, 0.0, 0.015)),
		(60, "chest", (0.0, 0.0, 0.0)),
		(1, "head", (0.0, 0.0, 0.0)),
		(30, "head", (0.02, 0.10, 0.0)),
		(60, "head", (0.0, 0.0, 0.0)),
		(1, "upper_arm.R", (1.10, 0.0, 0.0)),
		(30, "upper_arm.R", (1.18, 0.0, 0.0)),
		(60, "upper_arm.R", (1.10, 0.0, 0.0)),
		(1, "upper_arm.L", (0.95, 0.0, 0.0)),
		(30, "upper_arm.L", (1.02, 0.0, 0.0)),
		(60, "upper_arm.L", (0.95, 0.0, 0.0)),
		(1, "forearm.R", (-0.35, 0.0, 0.0)),
		(30, "forearm.R", (-0.28, 0.0, 0.0)),
		(60, "forearm.R", (-0.35, 0.0, 0.0)),
		(1, "forearm.L", (-0.45, 0.0, 0.0)),
		(30, "forearm.L", (-0.38, 0.0, 0.0)),
		(60, "forearm.L", (-0.45, 0.0, 0.0)),
	])
	make_action(arm, "walk", [
		(1, "thigh.R", (0.30, 0.0, 0.0)), (13, "thigh.R", (-0.30, 0.0, 0.0)), (25, "thigh.R", (0.30, 0.0, 0.0)),
		(1, "thigh.L", (-0.30, 0.0, 0.0)), (13, "thigh.L", (0.30, 0.0, 0.0)), (25, "thigh.L", (-0.30, 0.0, 0.0)),
		(1, "shin.R", (0.20, 0.0, 0.0)), (13, "shin.R", (0.0, 0.0, 0.0)), (25, "shin.R", (0.20, 0.0, 0.0)),
		(1, "shin.L", (0.0, 0.0, 0.0)), (13, "shin.L", (0.20, 0.0, 0.0)), (25, "shin.L", (0.0, 0.0, 0.0)),
		(1, "upper_arm.R", (-0.24, 0.0, 0.0)), (13, "upper_arm.R", (0.30, 0.0, 0.0)), (25, "upper_arm.R", (-0.24, 0.0, 0.0)),
		(1, "upper_arm.L", (0.24, 0.0, 0.0)), (13, "upper_arm.L", (-0.20, 0.0, 0.0)), (25, "upper_arm.L", (0.24, 0.0, 0.0)),
	])
	make_action(arm, "attack", [
		(1, "upper_arm.R", (0.0, 0.0, 0.0)),
		(6, "upper_arm.R", (-1.5, 0.0, 0.0)),
		(12, "upper_arm.R", (0.9, 0.0, 0.0)),
		(19, "upper_arm.R", (0.0, 0.0, 0.0)),
		(1, "forearm.R", (0.0, 0.0, 0.0)),
		(6, "forearm.R", (-0.9, 0.0, 0.0)),
		(12, "forearm.R", (-0.2, 0.0, 0.0)),
		(19, "forearm.R", (0.0, 0.0, 0.0)),
	])
	arm.animation_data.action = None

	parent_to(arm, root)
	return root


# ---------------------------------------------------------------- 通用原型：四足/鸟/蝙蝠/蜘蛛/甲壳/蠕虫/眼魔


def _creature_mat(key, color, style, size=160, normal=True, rough=0.95):
	return tex_material(key, color, rough, style, 0.22, size, normal)


def _spike_row(prefix, y0, y1, z0, z1, count, r, material, back_tilt=0.6):
	"""沿脊背排列的尖刺（鬃毛/骨刺）：用短圆锥近似。"""
	for i in range(count):
		t = float(i) / max(count - 1, 1)
		y = y0 + (y1 - y0) * t
		z = z0 + (z1 - z0) * t
		cylinder("%s_%d" % (prefix, i), r, 0.0, r * 3.2,
				 (0, y, z), material, rot=(-back_tilt, 0, 0), segments=8)


def _quad_leg(root, idx, x, y, hip_z, r0, r1, m_leg, m_hoof, knee_fwd=0.04, embed=0.14):
	"""四足腿：大腿深埋躯干 + 膝关节球 + 小腿 + 蹄，避免腿身分离感。"""
	pv = empty("leg_%d" % idx, (x, y, hip_z))
	parent_to(pv, root)
	knee_z = max(hip_z * 0.45, 0.06)
	thigh = limb("leg_%d_thigh" % idx, (x, y, hip_z + embed),
				 (x, y + knee_fwd, knee_z), r0 * 1.20, r0 * 0.88, m_leg, segments=12)
	parent_to(thigh, pv)
	knee = ellipsoid("leg_%d_knee" % idx, 1.0, (x, y + knee_fwd, knee_z), m_leg,
					 scale=(r0 * 0.92, r0 * 0.92, r0 * 0.92), segments=14, rings=10)
	parent_to(knee, pv)
	shin = limb("leg_%d_shin" % idx, (x, y + knee_fwd, knee_z),
				(x, y + knee_fwd * 0.55, 0.06), r0 * 0.82, r1, m_leg, segments=12)
	parent_to(shin, pv)
	hoof = ellipsoid("leg_%d_hoof" % idx, 1.0, (x, y + knee_fwd * 0.55 + 0.015, 0.048),
					 m_hoof, scale=(r1 * 1.15, r1 * 1.95, 0.048),
					 segments=12, rings=8)
	parent_to(hoof, pv)


def build_quadruped(cfg, key):
	"""四足动物原型：躯干 + 单段颈 + 头/耳/口鼻 + 尾巴 + leg_0..3 枢轴。"""
	size = int(cfg.get("tex_size", 160))
	m_body = _creature_mat(key + "_fur", cfg["color"], cfg.get("style", "fur"),
						   size, True, cfg.get("rough", 0.95))
	m_dark = _creature_mat(key + "_dark", cfg.get("color_dark", cfg["color"]), cfg.get("style", "fur"), size)
	m_hoof = _creature_mat(key + "_hoof", cfg.get("hoof", (0.16, 0.14, 0.12)), "leather", max(96, size // 2), False)
	m_eye = make_material(key + "_eye", (0.06, 0.05, 0.04), 0.4)
	if cfg.get("eye_glow"):
		m_eye = make_material(key + "_eye", cfg["eye_glow"], 0.4,
							  emission=cfg["eye_glow"], emission_strength=2.0)

	root = empty("ModelRoot", (0, 0, 0))
	hx, hl, hz = cfg["body"]
	bz = cfg["body_z"]
	torso = ellipsoid("torso", 1.0, (0, 0, bz), m_body,
					  scale=(hx, hl, hz), segments=24, rings=16)
	parent_to(torso, root)
	chest = ellipsoid("chest", 1.0, (0, hl * 0.35, bz - hz * 0.05), m_body,
					  scale=(hx * 1.04, hl * 0.55, hz * 1.02), segments=20, rings=12)
	parent_to(chest, root)
	rump = ellipsoid("rump", 1.0, (0, -hl * 0.45, bz), m_body,
					 scale=(hx * 0.92, hl * 0.5, hz * 0.95), segments=20, rings=12)
	parent_to(rump, root)

	# 颈部与头部
	neck = cfg.get("neck", 0.22)
	neck_start = (0, hl * 0.42, bz + hz * 0.10)
	neck_end = (0, hl * 0.42 + neck * 0.72, bz + hz * 0.10 + neck * 0.72)
	nk = limb("neck", neck_start, neck_end, cfg.get("neck_r", 0.10), cfg.get("neck_r", 0.10) * 0.82,
			  m_body, segments=16)
	parent_to(nk, root)
	hhx, hhy, hhz = cfg["head"]
	head_c = (0, neck_end[1] + hhy * 0.55, neck_end[2] + hhz * 0.35)
	head = ellipsoid("head", 1.0, head_c, m_body, scale=(hhx, hhy, hhz), segments=20, rings=14)
	parent_to(head, root)
	snout_len = cfg.get("snout", hhy * 0.55)
	snout = ellipsoid("snout", 1.0, (0, head_c[1] + hhy * 0.72, head_c[2] - hhz * 0.18),
					  m_body, scale=(hhx * 0.62, snout_len, hhz * 0.52), segments=16, rings=10)
	parent_to(snout, root)
	nose = ellipsoid("nose", 1.0, (0, head_c[1] + hhy * 0.72 + snout_len * 0.85, head_c[2] - hhz * 0.22),
					 m_dark, scale=(hhx * 0.30, 0.028, hhz * 0.26), segments=12, rings=8)
	parent_to(nose, root)
	for sx in (-1.0, 1.0):
		eye = ellipsoid("eye_%s" % ("l" if sx < 0 else "r"), 1.0,
						(sx * hhx * 0.62, head_c[1] + hhy * 0.52, head_c[2] + hhz * 0.28),
						m_eye, scale=(0.024, 0.018, 0.024), segments=12, rings=8)
		parent_to(eye, root)
		ear_l, ear_w, ear_rot = cfg.get("ears", (0.10, 0.05, 0.35))
		ear = ellipsoid("ear_%s" % ("l" if sx < 0 else "r"), 1.0,
						(sx * hhx * 0.72, head_c[1] - hhy * 0.12, head_c[2] + hhz * 0.55),
						m_body, scale=(ear_w, ear_l * 0.55, ear_l),
						rot=(0.0, 0.0, sx * ear_rot), segments=14, rings=10)
		parent_to(ear, root)

	# 牛角 / 长角
	horn = cfg.get("horns", "")
	if horn == "bull":
		for sx in (-1.0, 1.0):
			a = (sx * hhx * 0.62, head_c[1], head_c[2] + hhz * 0.72)
			b = (sx * (hhx + 0.14), head_c[1] + 0.05, head_c[2] + hhz * 1.05)
			hr = capsule_between("horn_%s" % ("l" if sx < 0 else "r"), a, b, 0.035, m_hoof,
								 segments=10, rings=6)
			parent_to(hr, root)
	elif horn == "big":
		for sx in (-1.0, 1.0):
			a = (sx * hhx * 0.55, head_c[1] - 0.02, head_c[2] + hhz * 0.62)
			b = (sx * (hhx + 0.20), head_c[1] - 0.16, head_c[2] + hhz * 1.25)
			hr = capsule_between("horn_%s" % ("l" if sx < 0 else "r"), a, b, 0.055, m_hoof,
								 segments=12, rings=6)
			parent_to(hr, root)

	# 尾巴
	tail = cfg.get("tail", (0.24, 0.03, 0.10))
	if tail[0] > 0.0:
		a = (0, -hl * 0.92, bz - hz * 0.10)
		b = (0, -hl * 0.92 - tail[0] * 0.75, bz - hz * 0.10 + tail[2])
		tl = limb("tail", a, b, tail[1], tail[1] * 0.5, m_body, segments=12)
		parent_to(tl, root)
		if cfg.get("tail_tuft", 0.0) > 0.0:
			tip2 = (b[0], b[1] - tail[0] * 0.30, b[2] + tail[2] * 0.30)
			tuft = capsule_between("tail_tuft", b, tip2, tail[1] * 2.4, m_body,
								   segments=12, rings=8)
			parent_to(tuft, root)

	# 四条腿（前两只 + 后两只），枢轴保持 leg_0..3
	leg_cfg = cfg["legs"]
	xs = hx * leg_cfg.get("x", 0.58)
	front_y = hl * leg_cfg.get("front", 0.55)
	back_y = -hl * leg_cfg.get("back", 0.55)
	hip_z = bz - hz * 0.30
	r0 = leg_cfg.get("r0", 0.070)
	r1 = leg_cfg.get("r1", 0.042)
	for i, (sx, y) in enumerate(((-1.0, front_y), (1.0, front_y), (-1.0, back_y), (1.0, back_y))):
		_quad_leg(root, i, sx * xs, y, hip_z, r0, r1, m_body, m_hoof,
				  knee_fwd=leg_cfg.get("knee", 0.04))

	# 花色（奶牛斑块）
	if cfg.get("patches"):
		m_patch = _creature_mat(key + "_patch", cfg["patches"], "fur", size)
		rnd = random.Random(_hash_seed(key))
		for i in range(5):
			sx = 1.0 if i % 2 == 0 else -1.0
			loc = (sx * hx * 0.92, (rnd.random() - 0.5) * hl * 0.9, bz + (rnd.random() - 0.5) * hz * 0.8)
			pt = ellipsoid("patch_%d" % i, 1.0, loc, m_patch,
						   scale=(0.02, 0.14 + rnd.random() * 0.10, 0.12 + rnd.random() * 0.08),
						   segments=12, rings=8)
			parent_to(pt, root)

	# 羊毛/绒毛团
	wool = int(cfg.get("wool", 0))
	if wool > 0:
		rnd = random.Random(_hash_seed(key) + 3)
		for i in range(wool):
			ang = rnd.random() * math.tau
			loc = (math.cos(ang) * hx * 0.75, (rnd.random() - 0.5) * hl * 1.4, bz + math.sin(ang) * hz * 0.7)
			wb = ellipsoid("wool_%d" % i, 0.10 + rnd.random() * 0.05, loc, m_body,
						   segments=12, rings=8)
			parent_to(wb, root)

	# 脊背尖刺/鬃毛
	if cfg.get("spikes", 0) > 0:
		_spike_row("spike", -hl * 0.55, hl * 0.45, bz + hz * 0.85, bz + hz * 0.70,
				   cfg["spikes"], cfg.get("spike_r", 0.035), m_hoof, back_tilt=0.55)

	# 獠牙
	if cfg.get("tusks"):
		for sx in (-1.0, 1.0):
			a = (sx * hhx * 0.46, head_c[1] + hhy * 0.75, head_c[2] - hhz * 0.42)
			b = (sx * hhx * 0.60, head_c[1] + hhy * 0.86, head_c[2] - hhz * 0.05)
			tk = capsule_between("tusk_%s" % ("l" if sx < 0 else "r"), a, b, 0.017, m_hoof)
			parent_to(tk, root)

	return root


def build_bird(cfg, key):
	"""鸟类原型：椭球躯干 + 紧凑头部/喙/冠 + wing_left/right 翅膀 + leg_left/right 腿。"""
	size = int(cfg.get("tex_size", 128))
	m_body = _creature_mat(key + "_feather", cfg["color"], "fur", size)
	m_dark = _creature_mat(key + "_dark", cfg.get("color_dark", cfg["color"]), "fur", size)
	m_beak = _creature_mat(key + "_beak", cfg.get("beak", (0.62, 0.45, 0.16)), "bone", 96, False)
	m_leg = _creature_mat(key + "_leg", (0.55, 0.42, 0.22), "leather", 96, False)
	m_eye = make_material(key + "_eye", (0.05, 0.05, 0.05), 0.35)
	root = empty("ModelRoot", (0, 0, 0))
	bx, by, bz = cfg["body"]
	z = cfg["body_z"]
	body = ellipsoid("body", 1.0, (0, 0, z), m_body, scale=(bx, by, bz), segments=20, rings=14)
	parent_to(body, root)
	head_c = (0, by * 0.62, z + bz * 0.92)
	head = ellipsoid("head", 1.0, head_c, m_body,
					 scale=(bx * 0.54, by * 0.42, bz * 0.54), segments=18, rings=12)
	parent_to(head, root)
	beak_depth = cfg.get("beak_len", 0.09)
	beak = cylinder("beak", 0.0, bx * 0.30, beak_depth, (0, 0, 0), m_beak,
					rot=(math.pi * 0.5, 0, 0), segments=12)
	beak.location = (0, head_c[1] + by * 0.38, head_c[2] - bz * 0.04)
	parent_to(beak, root)
	for sx in (-1.0, 1.0):
		eye = ellipsoid("eye_%s" % ("l" if sx < 0 else "r"), 1.0,
						(sx * bx * 0.34, head_c[1] + by * 0.22, head_c[2] + bz * 0.16),
						m_eye, scale=(0.019, 0.014, 0.019), segments=10, rings=6)
		parent_to(eye, root)
		wing = empty("wing_%s" % ("left" if sx < 0 else "right"), (sx * bx * 0.52, -by * 0.04, z + bz * 0.10))
		parent_to(wing, root)
		wm = ellipsoid("wing_mesh_%s" % ("l" if sx < 0 else "r"), 1.0,
					   (sx * bx * 0.60, -by * 0.04, z + bz * 0.02), m_dark,
					   scale=(bx * 0.52, by * 0.66, bz * 0.16),
					   rot=(0.0, 0.0, sx * 0.22), segments=14, rings=8)
		parent_to(wm, wing)
		leg = empty("leg_%s" % ("left" if sx < 0 else "right"), (sx * bx * 0.30, 0, z - bz * 0.85))
		parent_to(leg, root)
		shin = limb("leg_mesh_%s" % ("l" if sx < 0 else "r"),
					(sx * bx * 0.30, 0, z - bz * 0.80), (sx * bx * 0.30, 0.01, 0.03),
					0.017, 0.014, m_leg, segments=8)
		parent_to(shin, leg)
		foot = box("foot_%s" % ("l" if sx < 0 else "r"), (0.040, 0.055, 0.016),
				   (sx * bx * 0.30, 0.028, 0.014), m_leg, bevel=0.005)
		parent_to(foot, leg)
		for j in (-1, 0, 1):
			toe = capsule_between("toe_%s_%d" % ("l" if sx < 0 else "r", j + 1),
								  (sx * bx * 0.30 + j * 0.014, 0.045, 0.012),
								  (sx * bx * 0.30 + j * 0.018, 0.085, 0.010),
								  0.008, m_leg, segments=6, rings=4)
			parent_to(toe, leg)
	if cfg.get("comb"):
		m_comb = make_material(key + "_comb", cfg["comb"], 0.8)
		for i, dy in enumerate((-0.030, 0.0, 0.030)):
			lobe = ellipsoid("comb_%d" % i, 1.0,
							 (0, head_c[1] + dy, head_c[2] + bz * 0.46),
							 m_comb, scale=(bx * 0.10, by * 0.16, bz * 0.20),
							 segments=12, rings=8)
			parent_to(lobe, root)
	if cfg.get("tail"):
		for i, dx in enumerate((-0.030, 0.0, 0.030)):
			tf = box("tail_feather_%d" % i, (0.022, 0.150, 0.012),
					 (dx, -by * 0.92, z + bz * 0.18), m_dark,
					 rot=(-1.15 - i * 0.08, 0, 0), bevel=0.004)
			parent_to(tf, root)
	return root


def build_bat(cfg, key):
	"""蝙蝠原型：绒毛小躯体 + 耳朵 + 双翼膜（wing_left/right 枢轴）。"""
	size = int(cfg.get("tex_size", 128))
	m = _creature_mat(key + "_fur", cfg["color"], "fur", size)
	m_mem = _creature_mat(key + "_membrane", cfg.get("membrane", (0.20, 0.17, 0.20)), "leather", size)
	root = empty("ModelRoot", (0, 0, 0))
	bx, by, bz = cfg["body"]
	z = cfg["body_z"]
	body = ellipsoid("body", 1.0, (0, 0, z), m, scale=(bx, by, bz), segments=18, rings=12)
	parent_to(body, root)
	head = ellipsoid("head", 1.0, (0, by * 0.72, z + bz * 0.9), m,
					 scale=(bx * 0.72, by * 0.55, bz * 0.72), segments=16, rings=10)
	parent_to(head, root)
	for sx in (-1.0, 1.0):
		ear = ellipsoid("ear_%s" % ("l" if sx < 0 else "r"), 1.0,
						(sx * bx * 0.35, by * 0.66, z + bz * 1.65), m,
						scale=(0.022, 0.016, 0.070), rot=(0, sx * 0.25, 0), segments=10, rings=8)
		parent_to(ear, root)
		eye = ellipsoid("eye_%s" % ("l" if sx < 0 else "r"), 1.0,
						(sx * bx * 0.32, by * 1.02, z + bz * 1.02),
						make_material(key + "_eye", (0.75, 0.55, 0.1), 0.4,
									  emission=(0.8, 0.55, 0.08), emission_strength=1.5),
						scale=(0.012, 0.008, 0.012), segments=8, rings=6)
		parent_to(eye, root)
		wing = empty("wing_%s" % ("left" if sx < 0 else "right"), (sx * bx * 0.6, 0, z))
		parent_to(wing, root)
		span = cfg.get("wingspan", 0.55) * 0.5
		verts = [
			(sx * bx * 0.3, 0.02, 0.0), (sx * span, 0.10, 0.02), (sx * span * 0.9, -0.10, 0.0),
			(sx * span * 0.55, -0.20, -0.02), (sx * bx * 0.3, -0.10, 0.0),
		]
		faces = [(0, 1, 2), (0, 2, 3), (0, 3, 4)]
		mem = new_mesh_object("wing_mesh_%s" % ("l" if sx < 0 else "r"), verts, faces, m_mem,
							  bevel=0.0, smooth=True)
		mem.location = (sx * bx * 0.6, 0, z)
		parent_to(mem, wing)
	leg = limb("legs", (0, -by * 0.5, z - bz * 0.5), (0, -by * 0.7, 0.03), 0.014, 0.010, m, segments=8)
	parent_to(leg, root)
	return root


def build_spider(cfg, key):
	"""蜘蛛原型：腹部+头胸部 + 8 条两段腿（leg_0..7）。"""
	size = int(cfg.get("tex_size", 128))
	m = _creature_mat(key + "_chitin", cfg["color"], "leather", size)
	m_dark = _creature_mat(key + "_dark", cfg.get("color_dark", cfg["color"]), "leather", size)
	root = empty("ModelRoot", (0, 0, 0))
	z = cfg.get("body_z", 0.24)
	abd = ellipsoid("abdomen", 1.0, (0, -0.10, z), m, scale=(0.16, 0.20, 0.14), segments=20, rings=12)
	parent_to(abd, root)
	head = ellipsoid("cephalothorax", 1.0, (0, 0.08, z), m_dark,
					 scale=(0.11, 0.10, 0.09), segments=18, rings=10)
	parent_to(head, root)
	eye_c = cfg.get("eye", (0.8, 0.2, 0.1))
	for i in range(4):
		sx = -1.0 if i % 2 == 0 else 1.0
		eye = ellipsoid("eye_%d" % i, 1.0, (sx * 0.035, 0.16, z + 0.035 - (i // 2) * 0.02),
						make_material(key + "_eye%d" % i, eye_c, 0.4, emission=eye_c, emission_strength=1.8),
						scale=(0.012, 0.010, 0.012), segments=8, rings=6)
		parent_to(eye, root)
	leg_r = cfg.get("leg_r", 0.016)
	for i in range(8):
		side = -1.0 if i < 4 else 1.0
		idx = i % 4
		y = 0.10 - idx * 0.09
		hip = empty("leg_%d" % i, (side * 0.08, y, z - 0.02))
		parent_to(hip, root)
		knee = (side * (0.20 + idx * 0.02), y + 0.03, z + 0.10)
		seg1 = limb("leg_%d_a" % i, (side * 0.08, y, z - 0.02), knee, leg_r, leg_r * 0.85, m_dark, segments=8)
		parent_to(seg1, hip)
		seg2 = limb("leg_%d_b" % i, knee, (side * (0.34 + idx * 0.03), y + 0.06, 0.02),
					leg_r * 0.85, leg_r * 0.55, m_dark, segments=8)
		parent_to(seg2, hip)
	return root


def build_crab(cfg, key):
	"""甲壳类原型：扁平壳 + 6 条腿（leg_0..5）+ 双螯（钳形）。"""
	size = int(cfg.get("tex_size", 128))
	m = _creature_mat(key + "_shell", cfg["color"], "stone", size)
	m_dark = _creature_mat(key + "_dark", cfg.get("color_dark", cfg["color"]), "stone", size)
	root = empty("ModelRoot", (0, 0, 0))
	z = cfg.get("body_z", 0.20)
	shell = ellipsoid("shell", 1.0, (0, 0, z), m, scale=(0.30, 0.24, 0.075), segments=24, rings=12)
	parent_to(shell, root)
	ridge = ellipsoid("shell_ridge", 1.0, (0, 0.02, z + 0.03), m,
					  scale=(0.20, 0.16, 0.05), segments=18, rings=10)
	parent_to(ridge, root)
	belly = ellipsoid("belly", 1.0, (0, 0, z - 0.05), m_dark,
					  scale=(0.25, 0.20, 0.045), segments=18, rings=10)
	parent_to(belly, root)
	for sx in (-1.0, 1.0):
		stalk = capsule_between("eye_stalk_%s" % ("l" if sx < 0 else "r"),
								(sx * 0.055, 0.15, z + 0.03), (sx * 0.065, 0.17, z + 0.12),
								0.010, m_dark, segments=8, rings=6)
		parent_to(stalk, root)
		eye = ellipsoid("eye_%s" % ("l" if sx < 0 else "r"), 1.0,
						(sx * 0.065, 0.17, z + 0.135), make_material(key + "_eye", (0.06, 0.06, 0.07), 0.35),
						scale=(0.015, 0.015, 0.015), segments=10, rings=8)
		parent_to(eye, root)
		arm = capsule_between("claw_arm_%s" % ("l" if sx < 0 else "r"),
							  (sx * 0.20, 0.14, z), (sx * 0.28, 0.22, z + 0.01),
							  0.034, m, segments=10, rings=6)
		parent_to(arm, root)
		jaw_up = capsule_between("claw_up_%s" % ("l" if sx < 0 else "r"),
								 (sx * 0.28, 0.22, z + 0.01), (sx * 0.38, 0.31, z + 0.035),
								 0.034, m, segments=10, rings=6)
		parent_to(jaw_up, root)
		jaw_dn = capsule_between("claw_dn_%s" % ("l" if sx < 0 else "r"),
								 (sx * 0.28, 0.22, z + 0.01), (sx * 0.37, 0.31, z - 0.02),
								 0.028, m_dark, segments=10, rings=6)
		parent_to(jaw_dn, root)
	leg_r = cfg.get("leg_r", 0.015)
	for i in range(6):
		side = -1.0 if i < 3 else 1.0
		idx = i % 3
		y = 0.05 - idx * 0.09
		hip = empty("leg_%d" % i, (side * 0.25, y, z - 0.03))
		parent_to(hip, root)
		knee = (side * 0.34, y + 0.01, z + 0.03)
		seg1 = limb("leg_%d_a" % i, (side * 0.25, y, z - 0.03), knee, leg_r, leg_r * 0.9, m_dark, segments=8)
		parent_to(seg1, hip)
		seg2 = limb("leg_%d_b" % i, knee, (side * 0.41, y + 0.03, 0.015),
					leg_r * 0.9, leg_r * 0.6, m_dark, segments=8)
		parent_to(seg2, hip)
	return root


def build_worm(cfg, key):
	"""蠕虫原型：连续分节躯体（无腿）+ 前端口器齿环。"""
	size = int(cfg.get("tex_size", 128))
	m = _creature_mat(key + "_skin", cfg["color"], "skin", size)
	m_dark = _creature_mat(key + "_dark", cfg.get("color_dark", cfg["color"]), "skin", size)
	m_teeth = _creature_mat(key + "_teeth", (0.80, 0.76, 0.62), "bone", 96, False)
	root = empty("ModelRoot", (0, 0, 0))
	segs = int(cfg.get("segments", 10))
	length = cfg.get("length", 1.1)
	r = cfg.get("radius", 0.16)
	arch = cfg.get("arch", 0.55)
	head_pos = (0, 0, 0.3)
	head_r = r * 0.55
	for i in range(segs):
		t = float(i) / max(segs - 1, 1)
		y = -length * 0.5 + length * 0.62 * t
		rr = r * (1.0 - 0.45 * t)
		z = rr + 0.012 + arch * t * t
		seg = ellipsoid("segment_%d" % i, 1.0, (0, y, z), m if i % 2 == 0 else m_dark,
						scale=(rr, length / segs * 0.85, rr), segments=18, rings=12)
		parent_to(seg, root)
		if i == segs - 1:
			head_pos = (0, y + rr * 0.35, z)
			head_r = rr
	mouth = torus("mouth", head_r * 0.55, head_r * 0.16, head_pos, m_dark,
				  rot=(math.pi * 0.5, 0, 0), major_seg=18, minor_seg=6)
	parent_to(mouth, root)
	for i in range(10):
		a = math.tau * i / 10.0
		tooth = capsule_between("tooth_%d" % i,
								(0, head_pos[1] + 0.02, head_pos[2]),
								(math.cos(a) * head_r * 0.42, head_pos[1] + 0.10,
								 head_pos[2] + math.sin(a) * head_r * 0.42),
								0.011, m_teeth, segments=6, rings=4)
		parent_to(tooth, root)
	return root


def build_eye_monster(cfg, key):
	"""眼魔原型：悬浮巨眼球 + 虹膜/瞳孔 + 下垂触须。"""
	size = int(cfg.get("tex_size", 160))
	m = _creature_mat(key + "_hide", cfg["color"], "leather", size)
	m_dark = _creature_mat(key + "_dark", cfg.get("color_dark", cfg["color"]), "skin", size)
	iris_c = cfg.get("iris", (0.55, 0.10, 0.08))
	m_iris = make_material(key + "_iris", iris_c, 0.45, emission=iris_c, emission_strength=0.7)
	root = empty("ModelRoot", (0, 0, 0))
	z = cfg.get("body_z", 0.95)
	r = cfg.get("radius", 0.45)
	ball = ellipsoid("eyeball", 1.0, (0, 0, z), m, scale=(r, r, r), segments=28, rings=18)
	parent_to(ball, root)
	socket = torus("eye_socket", r * 0.44, r * 0.045, (0, r * 0.80, z), m_dark,
				   rot=(math.pi * 0.5, 0, 0), major_seg=24, minor_seg=8)
	parent_to(socket, root)
	iris = ellipsoid("iris", 1.0, (0, r * 0.88, z), m_iris,
					 scale=(r * 0.52, r * 0.22, r * 0.52), segments=20, rings=12)
	parent_to(iris, root)
	pupil = ellipsoid("pupil", 1.0, (0, r * 1.02, z),
					  make_material(key + "_pupil", (0.03, 0.02, 0.03), 0.3),
					  scale=(r * 0.16, r * 0.08, r * 0.40), segments=16, rings=10)
	parent_to(pupil, root)
	veins = int(cfg.get("tentacles", 7))
	for i in range(veins):
		a = math.tau * i / veins
		x = math.cos(a) * r * 0.55
		y = math.sin(a) * r * 0.55
		top = (x, y, z - r * 0.72)
		mid = (x * 1.35, y * 1.35, z - r * 1.25)
		bot = (x * 1.55, y * 1.55, z - r * 1.85)
		t1 = limb("tentacle_%d_a" % i, top, mid, r * 0.09, r * 0.07, m_dark, segments=10)
		parent_to(t1, root)
		t2 = limb("tentacle_%d_b" % i, mid, bot, r * 0.07, r * 0.02, m_dark, segments=10)
		parent_to(t2, root)
	return root


# ---------------------------------------------------------------- 单位配方（生物 / 丧尸变体）

QUAD_RECIPES = {
	"cow": dict(color=(0.78, 0.74, 0.66), color_dark=(0.60, 0.55, 0.48),
				patches=(0.36, 0.24, 0.16), style="skin", tex_size=160,
				body=(0.34, 0.62, 0.36), body_z=1.02, neck=0.30, neck_r=0.13,
				head=(0.13, 0.20, 0.14), snout=0.12, ears=(0.12, 0.05, 0.55),
				horns="bull", tail=(0.34, 0.022, -0.28), tail_tuft=1.0,
				legs=dict(r0=0.078, r1=0.048, x=0.60, front=0.55, back=0.55)),
	"pig": dict(color=(0.72, 0.54, 0.48), color_dark=(0.54, 0.40, 0.36), style="skin",
				body=(0.24, 0.44, 0.24), body_z=0.56, neck=0.10, neck_r=0.10,
				head=(0.12, 0.14, 0.12), snout=0.08, ears=(0.09, 0.07, 0.95),
				tail=(0.14, 0.016, 0.06),
				legs=dict(r0=0.052, r1=0.040, x=0.62, front=0.55, back=0.55)),
	"sheep": dict(color=(0.80, 0.78, 0.72), color_dark=(0.62, 0.60, 0.55), style="fur",
				  body=(0.27, 0.46, 0.28), body_z=0.74, neck=0.14, neck_r=0.09,
				  head=(0.10, 0.15, 0.11), snout=0.08, ears=(0.10, 0.06, 0.9),
				  wool=16, tail=(0.10, 0.03, 0.04),
				  legs=dict(r0=0.044, r1=0.034, x=0.62, front=0.55, back=0.55)),
	"rabbit": dict(color=(0.60, 0.50, 0.40), color_dark=(0.44, 0.36, 0.28), style="fur",
				   body=(0.14, 0.24, 0.15), body_z=0.30, neck=0.05, neck_r=0.06,
				   head=(0.08, 0.11, 0.09), snout=0.05, ears=(0.16, 0.035, 0.18),
				   tail=(0.05, 0.03, 0.03), tail_tuft=1.0, tex_size=128,
				   legs=dict(r0=0.040, r1=0.032, x=0.62, front=0.52, back=0.62)),
	"boar": dict(color=(0.34, 0.28, 0.23), color_dark=(0.24, 0.20, 0.16), style="fur",
				 body=(0.26, 0.52, 0.30), body_z=0.68, neck=0.12, neck_r=0.12,
				 head=(0.13, 0.18, 0.13), snout=0.10, ears=(0.07, 0.05, 0.65),
				 tusks=True, spikes=6, spike_r=0.030, tail=(0.16, 0.02, 0.08),
				 legs=dict(r0=0.062, r1=0.044, x=0.60, front=0.55, back=0.55)),
	"wolf_mutant": dict(color=(0.36, 0.35, 0.37), color_dark=(0.26, 0.25, 0.27), style="fur",
						body=(0.19, 0.50, 0.23), body_z=0.72, neck=0.24, neck_r=0.085,
						head=(0.10, 0.17, 0.10), snout=0.13, ears=(0.08, 0.04, 0.45),
						spikes=6, spike_r=0.036, tail=(0.46, 0.030, -0.02), tail_tuft=1.0,
						legs=dict(r0=0.050, r1=0.036, x=0.60, front=0.55, back=0.55)),
	"mutant_lizard": dict(color=(0.30, 0.44, 0.26), color_dark=(0.22, 0.33, 0.19), style="skin",
						  body=(0.20, 0.44, 0.15), body_z=0.38, neck=0.08, neck_r=0.08,
						  head=(0.11, 0.17, 0.08), snout=0.10, ears=(0.03, 0.02, 0.3),
						  spikes=8, spike_r=0.026, tail=(0.55, 0.05, 0.05), tex_size=128,
						  legs=dict(r0=0.045, r1=0.032, x=0.66, front=0.55, back=0.55)),
	"rat_giant": dict(color=(0.40, 0.36, 0.31), color_dark=(0.29, 0.26, 0.22), style="fur",
					  body=(0.15, 0.28, 0.14), body_z=0.30, neck=0.05, neck_r=0.055,
					  head=(0.08, 0.11, 0.08), snout=0.09, ears=(0.09, 0.06, 0.2),
					  tail=(0.45, 0.018, 0.04), tex_size=128,
					  legs=dict(r0=0.036, r1=0.028, x=0.60, front=0.55, back=0.55)),
	"fox": dict(color=(0.74, 0.38, 0.16), color_dark=(0.52, 0.24, 0.10), style="fur",
			   body=(0.19, 0.44, 0.22), body_z=0.56, neck=0.18, neck_r=0.075,
			   head=(0.10, 0.15, 0.09), snout=0.11, ears=(0.10, 0.055, 0.30),
			   tail=(0.55, 0.045, -0.05), tail_tuft=1.0, tex_size=160,
			   legs=dict(r0=0.045, r1=0.032, x=0.60, front=0.55, back=0.55)),
	"abyss_guardian": dict(color=(0.32, 0.20, 0.45), color_dark=(0.22, 0.13, 0.32), style="skin",
						   body=(0.45, 0.85, 0.48), body_z=1.08, neck=0.34, neck_r=0.18,
						   head=(0.19, 0.28, 0.20), snout=0.16, ears=(0.10, 0.05, 0.5),
						   horns="big", eye_glow=(1.0, 0.35, 0.10), spikes=10, spike_r=0.05,
						   tail=(0.50, 0.06, 0.16), tex_size=192,
						   legs=dict(r0=0.10, r1=0.06, x=0.58, front=0.55, back=0.55)),
}

BIRD_RECIPES = {
	"chicken": dict(color=(0.74, 0.68, 0.56), color_dark=(0.56, 0.48, 0.38),
					beak=(0.70, 0.50, 0.16), body=(0.14, 0.20, 0.16), body_z=0.32,
					beak_len=0.075, comb=(0.62, 0.10, 0.10), tail=True, tex_size=128),
	"bird": dict(color=(0.42, 0.52, 0.66), color_dark=(0.30, 0.38, 0.50),
				 beak=(0.58, 0.46, 0.20), body=(0.10, 0.17, 0.10), body_z=0.24,
				 beak_len=0.065, tail=True, tex_size=128),
	"seagull": dict(color=(0.92, 0.92, 0.90), color_dark=(0.66, 0.69, 0.72),
				  beak=(0.92, 0.66, 0.18), body=(0.18, 0.26, 0.18), body_z=0.26,
				  beak_len=0.08, tail=True, tex_size=128),
}

ZOMBIE_VARIANTS = {
	"zombie_normal": dict(tex_size=160),
	"zombie_runner": dict(skin=(0.44, 0.48, 0.38), shirt=(0.30, 0.27, 0.22),
						  pants=(0.22, 0.21, 0.19), scale=(0.92, 0.90, 1.04), tex_size=128),
	"zombie_spitter": dict(skin=(0.34, 0.46, 0.26), skin_dark=(0.26, 0.36, 0.20),
						   eye=(0.62, 1.0, 0.22), pustules=4, belly=0.25, tex_size=128),
	"zombie_burster": dict(skin=(0.52, 0.48, 0.28), eye=(1.0, 0.55, 0.10),
						   belly=0.85, pustules=8, tex_size=128),
	"zombie_screamer": dict(skin=(0.56, 0.54, 0.50), hair=(0.30, 0.30, 0.28),
							eye=(1.0, 0.92, 0.55), jaw_open=True, hair_style=0,
							scale=(0.94, 0.94, 1.0), tex_size=128),
	"zombie_armored": dict(armor=True, scale=(1.06, 1.0, 1.0), tex_size=128),
	"zombie_fatty": dict(belly=1.0, shirt=(0.40, 0.34, 0.26), pants=(0.28, 0.25, 0.22),
						 scale=(1.28, 1.18, 1.02), tex_size=128),
	"zombie_crawler": dict(scale=(1.10, 1.20, 0.58), skin=(0.40, 0.36, 0.30),
						   hair_style=0, tex_size=128),
	"zombie_player": dict(skin=(0.62, 0.50, 0.42), skin_dark=(0.50, 0.40, 0.33),
						  shirt=(0.25, 0.32, 0.40), shirt_dark=(0.18, 0.23, 0.30),
						  pants=(0.22, 0.25, 0.32), hair=(0.18, 0.13, 0.09),
						  eye=(0.78, 0.88, 1.0), tex_size=128),
	"zombie_alpha": dict(skin=(0.34, 0.42, 0.28), shirt=(0.22, 0.19, 0.17),
						 scale=(1.10, 1.05, 1.06), pustules=3, eye=(1.0, 0.50, 0.15),
						 tex_size=128),
	"zombie_giant": dict(skin=(0.36, 0.40, 0.30), shirt=(0.24, 0.21, 0.18),
						 belly=0.5, scale=(1.18, 1.12, 1.05), tex_size=128),
}


# ---------------------------------------------------------------- 通用原型：建筑 / 场景物件


def _bmat(key, color, style, size=128, normal=True, rough=0.9):
	return tex_material(key, color, rough, style, 0.30, size, normal)


def _emit(key, color, strength=2.0):
	return make_material(key, color, 0.6, emission=color, emission_strength=strength)


def _roof_gable(name, w, d, h, overhang, loc, material):
	hw = w * 0.5 + overhang
	hd = d * 0.5 + overhang
	verts = [(-hw, -hd, 0.0), (hw, -hd, 0.0), (hw, hd, 0.0), (-hw, hd, 0.0),
			 (0.0, -hd, h), (0.0, hd, h)]
	faces = [(0, 1, 2, 3), (0, 4, 1), (1, 4, 5, 2), (2, 5, 3), (3, 5, 4, 0)]
	return new_mesh_object(name, verts, faces, material, loc=loc, bevel=0.015,
						   bevel_segments=2, smooth=False)


def build_house(cfg, key):
	"""木/石房屋原型：地基 + 墙体 + 山墙屋顶 + 门 + 发光窗 + 可选烟囱/招牌。"""
	size = int(cfg.get("tex_size", 128))
	w, h, d = cfg["size"]
	m_wall = _bmat(key + "_wall", cfg["wall"], cfg.get("style", "wood"), size)
	m_wall2 = _bmat(key + "_wall2", cfg.get("trim", cfg["wall"]), "wood", size)
	m_roof = _bmat(key + "_roof", cfg["roof"], cfg.get("roof_style", "wood"), size)
	m_stone = _bmat(key + "_stone", (0.36, 0.35, 0.34), "stone", max(96, size // 2), False)
	m_door = _bmat(key + "_door", cfg.get("door_color", (0.24, 0.16, 0.10)), "wood", 96, False)
	m_glow = _emit(key + "_window", cfg.get("window_glow", (1.0, 0.78, 0.35)), 1.6)
	root = empty("ModelRoot", (0, 0, 0))
	base_h = float(cfg.get("base_h", 0.08))
	wall_t = float(cfg.get("wall_t", 0.18))
	found = box("foundation", (w + 0.3, d + 0.3, base_h), (0, 0, base_h * 0.5), m_stone,
				bevel=0.02, bevel_segments=2)
	parent_to(found, root)
	# 空心墙体：四周墙段围出可进入室内（前墙留门洞，门上方补门楣）
	wall_h = h
	wall_zc = base_h + wall_h * 0.5
	back_wall = box("wall_back", (w, wall_t, wall_h), (0, -(d * 0.5 - wall_t * 0.5), wall_zc),
					m_wall, bevel=0.03, bevel_segments=2)
	parent_to(back_wall, root)
	left_wall = box("wall_left", (wall_t, d, wall_h), (-(w * 0.5 - wall_t * 0.5), 0, wall_zc),
					m_wall, bevel=0.03, bevel_segments=2)
	parent_to(left_wall, root)
	right_wall = box("wall_right", (wall_t, d, wall_h), (w * 0.5 - wall_t * 0.5, 0, wall_zc),
					 m_wall, bevel=0.03, bevel_segments=2)
	parent_to(right_wall, root)
	# 门窗
	dw, dh = cfg.get("door", (1.0, 1.9))
	dw = float(dw)
	dh = float(dh)
	door_y = d * 0.5 - wall_t * 0.5
	left_seg = w * 0.5 - dw * 0.5
	if left_seg > 0.02:
		wl = box("wall_front_left", (left_seg, wall_t, wall_h),
				 (-(dw * 0.5 + left_seg * 0.5), door_y, wall_zc), m_wall,
				 bevel=0.03, bevel_segments=2)
		parent_to(wl, root)
		wr = box("wall_front_right", (left_seg, wall_t, wall_h),
				 (dw * 0.5 + left_seg * 0.5, door_y, wall_zc), m_wall,
				 bevel=0.03, bevel_segments=2)
		parent_to(wr, root)
	lintel_h = wall_h - dh
	if lintel_h > 0.02:
		lintel = box("wall_front_top", (dw, wall_t, lintel_h),
					 (0, door_y, base_h + dh + lintel_h * 0.5), m_wall,
					 bevel=0.02, bevel_segments=2)
		parent_to(lintel, root)
	# 屋顶独立节点（第三人称室内时隐藏）
	_roof_gable("roof", w, d, cfg.get("roof_h", max(0.8, w * 0.35)), 0.28,
				(0, 0, base_h + wall_h), m_roof)
	parent_to(bpy.context.scene.objects["roof"], root)
	# 门铰链节点：绕门洞左侧竖直旋转打开（door 子网格相对铰链偏移半门宽）
	door_front_y = d * 0.5 + 0.02
	hinge = empty("door_hinge", (-dw * 0.5, door_front_y, base_h))
	parent_to(hinge, root)
	door = box("door", (dw, 0.10, dh), (0, door_front_y, base_h + dh * 0.5), m_door,
			   bevel=0.012, bevel_segments=2)
	parent_to(door, hinge)
	# 门框：两侧门柱 + 门楣（不封堵门洞）
	for sx in (-1.0, 1.0):
		jamb = box("door_frame_%d" % int(sx), (0.09, 0.07, dh + 0.08),
				   (sx * (dw * 0.5 + 0.045), d * 0.5 + 0.015, base_h + (dh + 0.08) * 0.5),
				   m_wall2, bevel=0.01)
		parent_to(jamb, root)
	header = box("door_frame_top", (dw + 0.22, 0.07, 0.10),
				 (0, d * 0.5 + 0.015, base_h + dh + 0.05), m_wall2, bevel=0.01)
	parent_to(header, root)
	win_n = int(cfg.get("windows", 2))
	for i in range(win_n):
		wx = (-1.0 + 2.0 * i / max(win_n - 1, 1)) * w * 0.30 if win_n > 1 else 0.0
		win_z = base_h + h * 0.62
		if abs(wx) < dw * 0.5 + 0.28:
			# 与门洞 X 重叠：上移到门楣之上，空间不足则跳过避免悬空/堵门
			win_z = base_h + dh + 0.55
			if win_z + 0.39 > base_h + h - 0.05:
				continue
		win = box("window_%d" % i, (0.62, 0.06, 0.68), (wx, d * 0.5 + 0.035, win_z),
				  m_glow, bevel=0.01)
		parent_to(win, root)
		wf = box("window_frame_%d" % i, (0.72, 0.045, 0.78), (wx, d * 0.5 + 0.005, win_z),
				 m_wall2, bevel=0.008)
		parent_to(wf, root)
	# 四角立柱
	for sx in (-1.0, 1.0):
		for sy in (-1.0, 1.0):
			post = box("post_%d_%d" % (int(sx), int(sy)), (0.12, 0.12, h),
					   (sx * (w * 0.5 - 0.06), sy * (d * 0.5 - 0.06), base_h + h * 0.5), m_wall2,
					   bevel=0.012)
			parent_to(post, root)
	if cfg.get("chimney"):
		chim = box("chimney", (0.42, 0.42, 1.6), (w * 0.28, -d * 0.18, base_h + h + 0.75),
				   m_stone, bevel=0.02)
		parent_to(chim, root)
	if cfg.get("awning"):
		awn = box("awning", (w * 0.7, 1.1, 0.05), (0, d * 0.5 + 0.35, base_h + h * 0.88),
				  m_wall2, rot=(0.32, 0, 0), bevel=0.01)
		parent_to(awn, root)
	return root


def build_silo(cfg, key):
	"""筒仓：圆柱仓体 + 金属箍 + 半球顶 + 检修门。"""
	size = int(cfg.get("tex_size", 128))
	r, h = cfg["radius"], cfg["height"]
	m_body = _bmat(key + "_body", cfg["wall"], "wood", size)
	m_band = _bmat(key + "_band", cfg.get("trim", (0.30, 0.30, 0.30)), "stone", 96, False)
	m_roof = _bmat(key + "_roof", cfg["roof"], "leather", size)
	m_door = _bmat(key + "_door", (0.24, 0.17, 0.11), "wood", 96, False)
	root = empty("ModelRoot", (0, 0, 0))
	body = cylinder("silo_body", r, r * 0.96, h, (0, 0, h * 0.5), m_body, segments=24, smooth=True)
	parent_to(body, root)
	for i in range(3):
		band = torus("silo_band_%d" % i, r * 0.99, 0.035, (0, 0, h * (0.25 + i * 0.25)), m_band,
					 major_seg=24, minor_seg=6)
		parent_to(band, root)
	dome = ellipsoid("silo_dome", 1.0, (0, 0, h), m_roof, scale=(r * 1.02, r * 1.02, r * 0.55),
					 segments=24, rings=12)
	parent_to(dome, root)
	door = box("silo_door", (0.9, 0.10, 1.6), (0, r + 0.02, 0.95), m_door, bevel=0.01)
	parent_to(door, root)
	return root


def build_well(cfg, key):
	"""水井：石砌井圈 + 双立柱 + 小屋顶 + 吊桶。"""
	size = int(cfg.get("tex_size", 128))
	m_stone = _bmat(key + "_stone", (0.40, 0.39, 0.37), "stone", size)
	m_wood = _bmat(key + "_wood", (0.30, 0.21, 0.13), "wood", size)
	m_roof = _bmat(key + "_roof", (0.28, 0.20, 0.14), "wood", size)
	m_water = _emit(key + "_water", (0.18, 0.30, 0.36), 0.35)
	root = empty("ModelRoot", (0, 0, 0))
	ring = cylinder("well_ring", 0.85, 0.80, 0.75, (0, 0, 0.375), m_stone, segments=20, smooth=True)
	parent_to(ring, root)
	water = cylinder("well_water", 0.72, 0.72, 0.02, (0, 0, 0.72), m_water, segments=20)
	parent_to(water, root)
	for sx in (-1.0, 1.0):
		post = box("well_post_%d" % int(sx), (0.10, 0.10, 1.5), (sx * 0.78, 0, 1.05), m_wood,
				   bevel=0.012)
		parent_to(post, root)
	_roof_gable("well_roof", 1.9, 1.9, 0.55, 0.15, (0, 0, 1.75), m_roof)
	parent_to(bpy.context.scene.objects["well_roof"], root)
	bucket = cylinder("well_bucket", 0.16, 0.20, 0.26, (0, 0, 1.15), m_wood, segments=14, smooth=True)
	parent_to(bucket, root)
	rope = cylinder("well_rope", 0.012, 0.012, 0.45, (0, 0, 1.5), m_wood, segments=6)
	parent_to(rope, root)
	return root


def build_pen(cfg, key):
	"""畜栏：木栅围栏 + 饲料槽 + 可选棚屋/窝箱。"""
	size = int(cfg.get("tex_size", 128))
	w, d = cfg["size"]
	m_wood = _bmat(key + "_wood", cfg.get("wall", (0.42, 0.31, 0.20)), "wood", size)
	m_dark = _bmat(key + "_dark", (0.26, 0.19, 0.13), "wood", 96, False)
	m_roof = _bmat(key + "_roof", cfg.get("roof", (0.30, 0.24, 0.18)), "wood", 96)
	m_hay = _bmat(key + "_hay", (0.66, 0.56, 0.28), "fur", 96, False)
	root = empty("ModelRoot", (0, 0, 0))
	post_h = 0.95
	# 围栏立柱与横杆
	for sx in (-1.0, 1.0):
		for i in range(3):
			t = (-1.0 + i)
			px = sx * w * 0.5
			py = t * d * 0.33
			p = box("pen_post_%d_%d" % (int(sx), i), (0.09, 0.09, post_h),
					(px, py, post_h * 0.5), m_dark, bevel=0.01)
			parent_to(p, root)
	for sy in (-1.0, 1.0):
		m = box("pen_post_mid_%d" % int(sy), (0.09, 0.09, post_h),
				(0, sy * d * 0.5, post_h * 0.5), m_dark, bevel=0.01)
		parent_to(m, root)
	for sx in (-1.0, 1.0):
		for i in range(3):
			rail = box("pen_rail_x_%d_%d" % (int(sx), i), (0.07, d * 0.72, 0.07),
					   (sx * w * 0.5, 0, 0.42 + i * 0.20), m_wood, bevel=0.008)
			parent_to(rail, root)
	for sy in (-1.0, 1.0):
		for i in range(3):
			rail = box("pen_rail_y_%d_%d" % (int(sy), i), (w * 0.72, 0.07, 0.07),
					   (0, sy * d * 0.5, 0.42 + i * 0.20), m_wood, bevel=0.008)
			parent_to(rail, root)
	trough = box("pen_trough", (0.9, 0.32, 0.30), (0, -d * 0.28, 0.20), m_wood, bevel=0.02)
	parent_to(trough, root)
	hay = box("pen_hay", (0.6, 0.35, 0.50), (-w * 0.28, d * 0.10, 0.25), m_hay, bevel=0.05)
	parent_to(hay, root)
	if cfg.get("hutch"):
		hw, hh, hd = cfg["hutch"]
		hut = box("pen_hutch", (hw, hd, hh), (w * 0.30, -d * 0.18, hh * 0.5), m_wood,
				  bevel=0.03)
		parent_to(hut, root)
		_roof_gable("pen_hutch_roof", hw, hd, 0.45, 0.15, (w * 0.30, -d * 0.18, hh), m_roof)
		parent_to(bpy.context.scene.objects["pen_hutch_roof"], root)
	return root


def build_fence(cfg, key):
	"""栅栏：两柱三横杆（可拼接）。span=柱心距，height=柱高，按建筑格尺寸缩放。"""
	size = int(cfg.get("tex_size", 128))
	m_wood = _bmat(key + "_wood", cfg.get("wall", (0.42, 0.31, 0.20)), "wood", size)
	root = empty("ModelRoot", (0, 0, 0))
	span = float(cfg.get("span", 1.9))
	height = float(cfg.get("height", 1.05))
	post = float(cfg.get("post", 0.10))
	rail_h = max(0.045, height * 0.072)
	for sx in (-1.0, 1.0):
		p = box("fence_post_%d" % int(sx), (post, post, height),
				(sx * span * 0.5, 0, height * 0.5), m_wood, bevel=0.012)
		parent_to(p, root)
	for i in range(3):
		rail = box("fence_rail_%d" % i, (span * 0.99, 0.07, rail_h),
				   (0, 0, height * (0.36 + i * 0.23)), m_wood, bevel=0.008)
		parent_to(rail, root)
	return root


def build_fence_post(cfg, key):
	"""单格篱笆段：一根立柱 + 上下两道横杆向两侧延伸。
	相邻格横杆端点对接，连续放置即形成完整篱笆墙（立柱每隔 1m 一根）。"""
	size = int(cfg.get("tex_size", 128))
	m_wood = _bmat(key + "_wood", cfg.get("wall", (0.47, 0.34, 0.20)), "wood", size)
	root = empty("ModelRoot", (0, 0, 0))
	span = float(cfg.get("span", 1.0))
	height = float(cfg.get("height", 1.05))
	post = float(cfg.get("post", 0.09))
	post_mesh = box("fence_post", (post, post, height), (0, 0, height * 0.5),
					m_wood, bevel=0.01)
	parent_to(post_mesh, root)
	# 横杆长度略超格宽，保证相邻段无缝衔接
	rail_len = span + 0.02
	rail_h = max(0.06, height * 0.085)
	for i in range(2):
		rz = height * (0.86 if i == 0 else 0.50)
		rail = box("fence_rail_%d" % i, (rail_len, 0.05, rail_h),
				   (0, 0, rz), m_wood, bevel=0.006)
		parent_to(rail, root)
	return root


def build_scarecrow(cfg, key):
	"""稻草人：十字木架 + 稻草躯干/头 + 草帽 + 破布。"""
	size = int(cfg.get("tex_size", 128))
	m_wood = _bmat(key + "_wood", (0.30, 0.22, 0.14), "wood", size)
	m_straw = _bmat(key + "_straw", (0.70, 0.60, 0.30), "fur", 96, False)
	m_cloth = _bmat(key + "_cloth", (0.42, 0.30, 0.22), "cloth", 96, False)
	root = empty("ModelRoot", (0, 0, 0))
	pole = cylinder("scarecrow_pole", 0.05, 0.045, 1.7, (0, 0, 0.85), m_wood, segments=10)
	parent_to(pole, root)
	arms = cylinder("scarecrow_arms", 0.035, 0.035, 1.3, (0, 0, 1.25), m_wood,
					rot=(0, math.pi * 0.5, 0), segments=10)
	parent_to(arms, root)
	body = ellipsoid("scarecrow_body", 1.0, (0, 0, 1.12), m_cloth, scale=(0.22, 0.16, 0.34),
					 segments=16, rings=10)
	parent_to(body, root)
	head = ellipsoid("scarecrow_head", 1.0, (0, 0.02, 1.56), m_straw,
					 scale=(0.13, 0.13, 0.14), segments=14, rings=10)
	parent_to(head, root)
	hat = cylinder("scarecrow_hat_brim", 0.24, 0.20, 0.03, (0, 0.02, 1.68), m_straw, segments=16)
	parent_to(hat, root)
	hat_top = cylinder("scarecrow_hat_top", 0.11, 0.13, 0.16, (0, 0.02, 1.76), m_straw, segments=14)
	parent_to(hat_top, root)
	for sx in (-1.0, 1.0):
		tuft = ellipsoid("scarecrow_hand_%d" % int(sx), 1.0, (sx * 0.62, 0, 1.25), m_straw,
						 scale=(0.07, 0.07, 0.10), segments=10, rings=8)
		parent_to(tuft, root)
	return root


def build_chest(cfg, key):
	"""箱子：木箱体 + 拱形盖 + 金属包边 + 锁扣。"""
	size = int(cfg.get("tex_size", 128))
	w, h, d = cfg.get("size", (0.9, 0.55, 0.6))
	m_wood = _bmat(key + "_wood", cfg.get("wall", (0.38, 0.26, 0.15)), "wood", size)
	m_iron = _bmat(key + "_iron", (0.28, 0.28, 0.30), "stone", 96, False, 0.5)
	root = empty("ModelRoot", (0, 0, 0))
	body = box("chest_body", (w, d, h), (0, 0, h * 0.5), m_wood, bevel=0.02, bevel_segments=2)
	parent_to(body, root)
	lid = ellipsoid("chest_lid", 1.0, (0, 0, h), m_wood, scale=(w * 0.5, d * 0.5, h * 0.42),
					segments=18, rings=10)
	parent_to(lid, root)
	for sx in (-0.30, 0.30):
		band = box("chest_band_%s" % str(sx), (0.07, d * 1.02, h * 1.05), (sx * w, 0, h * 0.52),
				   m_iron, bevel=0.008)
		parent_to(band, root)
	lock = box("chest_lock", (0.11, 0.13, 0.06), (0, d * 0.5 + 0.025, h * 0.82), m_iron, bevel=0.008)
	parent_to(lock, root)
	return root


def build_table(cfg, key):
	"""工作台/实验台：台面 + 四腿 + 后挡板 + 台面工具。"""
	size = int(cfg.get("tex_size", 128))
	w, h, d = cfg.get("size", (1.8, 0.9, 0.9))
	m_wood = _bmat(key + "_wood", cfg.get("wall", (0.40, 0.28, 0.16)), "wood", size)
	m_dark = _bmat(key + "_dark", (0.24, 0.17, 0.11), "wood", 96, False)
	m_metal = _bmat(key + "_metal", (0.34, 0.35, 0.37), "stone", 96, False, 0.5)
	root = empty("ModelRoot", (0, 0, 0))
	top = box("table_top", (w, d, 0.10), (0, 0, h), m_wood, bevel=0.015, bevel_segments=2)
	parent_to(top, root)
	for sx in (-1.0, 1.0):
		for sy in (-1.0, 1.0):
			leg = box("table_leg_%d_%d" % (int(sx), int(sy)), (0.09, 0.09, h),
					  (sx * (w * 0.5 - 0.08), sy * (d * 0.5 - 0.08), h * 0.5), m_dark, bevel=0.01)
			parent_to(leg, root)
	board = box("table_board", (w * 0.95, 0.05, 0.55), (0, -d * 0.42, h + 0.32), m_dark, bevel=0.01)
	parent_to(board, root)
	for i in range(3):
		tool = box("table_tool_%d" % i, (0.05, 0.04, 0.26), (-w * 0.30 + i * 0.16, -d * 0.42, h + 0.48),
				   m_metal, bevel=0.006)
		parent_to(tool, root)
	if cfg.get("beakers"):
		for i in range(3):
			beaker = cylinder("beaker_%d" % i, 0.055, 0.06, 0.16,
							  (-0.35 + i * 0.35, 0.1, h + 0.08), _emit(key + "_liquid_%d" % i,
																	  cfg["beakers"][i], 0.8),
							  segments=12, smooth=True)
			parent_to(beaker, root)
	return root


def build_stove(cfg, key):
	"""炉灶/熔炉：石砌炉体 + 烟囱 + 发光炉口 + 铁架。"""
	size = int(cfg.get("tex_size", 128))
	w, h, d = cfg.get("size", (1.4, 1.3, 1.3))
	m_stone = _bmat(key + "_stone", cfg.get("wall", (0.38, 0.36, 0.34)), "stone", size)
	m_iron = _bmat(key + "_iron", (0.26, 0.26, 0.28), "stone", 96, False, 0.4)
	m_fire = _emit(key + "_fire", (1.0, 0.45, 0.12), 3.0)
	root = empty("ModelRoot", (0, 0, 0))
	body = box("stove_body", (w, d, h), (0, 0, h * 0.5), m_stone, bevel=0.03, bevel_segments=2)
	parent_to(body, root)
	chim = box("stove_chimney", (0.36, 0.36, 1.1), (w * 0.28, -d * 0.15, h + 0.55), m_stone, bevel=0.02)
	parent_to(chim, root)
	door = box("stove_door", (w * 0.40, 0.08, h * 0.42), (0, d * 0.5 + 0.02, h * 0.40), m_fire,
			   bevel=0.012)
	parent_to(door, root)
	rim = box("stove_rim", (w * 0.48, 0.05, h * 0.50), (0, d * 0.5 - 0.01, h * 0.40), m_iron,
			  bevel=0.01)
	parent_to(rim, root)
	pipe = cylinder("stove_pipe", 0.05, 0.05, 0.6, (-w * 0.34, d * 0.30, h + 0.30), m_iron, segments=10)
	parent_to(pipe, root)
	return root


def build_campfire(cfg, key):
	"""营火：石圈 + 交叉木柴 + 火焰 + 余烬。"""
	size = int(cfg.get("tex_size", 128))
	m_stone = _bmat(key + "_stone", (0.34, 0.33, 0.32), "stone", 96, False)
	m_wood = _bmat(key + "_wood", (0.28, 0.18, 0.10), "wood", 96, False)
	m_fire = _emit(key + "_fire", (1.0, 0.52, 0.14), 3.0)
	m_coal = _emit(key + "_coal", (0.9, 0.28, 0.06), 1.2)
	root = empty("ModelRoot", (0, 0, 0))
	for i in range(8):
		a = math.tau * i / 8.0
		rock = ellipsoid("fire_rock_%d" % i, 1.0, (math.cos(a) * 0.52, math.sin(a) * 0.52, 0.08),
						 m_stone, scale=(0.13, 0.11, 0.10), segments=12, rings=8)
		parent_to(rock, root)
	for i in range(4):
		a = math.tau * i / 4.0
		log = cylinder("fire_log_%d" % i, 0.055, 0.045, 0.9, (0, 0, 0.12), m_wood,
					   rot=(math.pi * 0.5, 0, a), segments=10)
		parent_to(log, root)
	flame = cylinder("fire_flame", 0.26, 0.0, 0.55, (0, 0, 0.42), m_fire, segments=12)
	parent_to(flame, root)
	flame2 = cylinder("fire_flame2", 0.16, 0.0, 0.38, (0.10, 0.06, 0.34), m_fire, segments=10)
	parent_to(flame2, root)
	for i in range(5):
		a = math.tau * i / 5.0
		coal = ellipsoid("fire_coal_%d" % i, 1.0, (math.cos(a) * 0.16, math.sin(a) * 0.16, 0.06),
						 m_coal, scale=(0.035, 0.03, 0.028), segments=10, rings=6)
		parent_to(coal, root)
	return root


def build_panel(cfg, key):
	"""墙板/地板/门：覆盖建筑模块化部件的平板原型。"""
	size = int(cfg.get("tex_size", 128))
	w, h, d = cfg["size"]
	m_main = _bmat(key + "_main", cfg.get("wall", (0.42, 0.33, 0.22)), cfg.get("style", "wood"), size)
	m_dark = _bmat(key + "_dark", cfg.get("trim", (0.26, 0.20, 0.14)), "wood", 96, False)
	root = empty("ModelRoot", (0, 0, 0))
	if cfg.get("flat"):
		panel = box("panel", (w, d, h), (0, 0, h * 0.5), m_main, bevel=0.02, bevel_segments=2)
		parent_to(panel, root)
	else:
		panel = box("panel", (w, d, h), (0, 0, h * 0.5), m_main, bevel=0.02, bevel_segments=2)
		parent_to(panel, root)
		for i in range(3):
			beam = box("panel_beam_%d" % i, (w * 1.02, d * 1.05, 0.09), (0, 0, h * (0.25 + i * 0.25)),
					   m_dark, bevel=0.008)
			parent_to(beam, root)
		for sx in (-1.0, 1.0):
			beam = box("panel_post_%d" % int(sx), (0.10, d * 1.05, h), (sx * w * 0.47, 0, h * 0.5),
					   m_dark, bevel=0.008)
			parent_to(beam, root)
	if cfg.get("door"):
		dw, dh = cfg["door"]
		hole = box("panel_door", (dw, d * 1.05, dh), (0, 0, dh * 0.5), m_dark, bevel=0.01)
		parent_to(hole, root)
	if cfg.get("spikes"):
		for i in range(cfg["spikes"]):
			x = (-1.0 + 2.0 * i / max(cfg["spikes"] - 1, 1)) * w * 0.40
			sp = cylinder("panel_spike_%d" % i, 0.05, 0.0, 0.22, (x, 0, h + 0.11), m_dark,
						  segments=8)
			parent_to(sp, root)
	return root


def build_barricade(cfg, key):
	"""路障：斜撑木板 + 沙袋/横杆。"""
	size = int(cfg.get("tex_size", 128))
	m_wood = _bmat(key + "_wood", (0.30, 0.22, 0.14), "wood", size)
	m_sand = _bmat(key + "_sand", (0.52, 0.46, 0.32), "cloth", 96, False)
	root = empty("ModelRoot", (0, 0, 0))
	for i in range(3):
		plank = box("barricade_plank_%d" % i, (2.0, 0.16, 0.07), (0, 0, 0.35 + i * 0.28),
					m_wood, rot=(0, 0, 0.12 * (i - 1)), bevel=0.01)
		parent_to(plank, root)
	for sx in (-1.0, 1.0):
		post = box("barricade_post_%d" % int(sx), (0.12, 0.12, 1.05), (sx * 0.92, 0, 0.525),
				   m_wood, rot=(0, 0, -sx * 0.18), bevel=0.01)
		parent_to(post, root)
	for i in range(4):
		sand = ellipsoid("barricade_sand_%d" % i, 1.0, (-0.65 + i * 0.43, 0.16, 0.10), m_sand,
						 scale=(0.20, 0.14, 0.10), segments=12, rings=8)
		parent_to(sand, root)
	return root


def build_spike_trap(cfg, key):
	"""尖刺陷阱：木质基座 + 交错尖刺。"""
	size = int(cfg.get("tex_size", 128))
	m_wood = _bmat(key + "_wood", (0.30, 0.21, 0.13), "wood", size)
	m_metal = _bmat(key + "_metal", (0.36, 0.36, 0.38), "stone", 96, False, 0.55)
	root = empty("ModelRoot", (0, 0, 0))
	base = box("trap_base", (0.9, 0.9, 0.10), (0, 0, 0.05), m_wood, bevel=0.015)
	parent_to(base, root)
	for i, (x, y) in enumerate(((-0.25, -0.25), (0.25, -0.25), (-0.25, 0.25), (0.25, 0.25), (0, 0))):
		sp = cylinder("trap_spike_%d" % i, 0.055, 0.0, 0.34, (x, y, 0.27), m_metal, segments=8)
		parent_to(sp, root)
	return root


def build_barbed_wire(cfg, key):
	"""铁丝网：木桩 + 多圈铁丝 + 倒刺。"""
	size = int(cfg.get("tex_size", 128))
	m_wood = _bmat(key + "_wood", (0.30, 0.22, 0.14), "wood", size)
	m_wire = make_material(key + "_wire", (0.30, 0.30, 0.32), 0.5, metallic=0.7)
	root = empty("ModelRoot", (0, 0, 0))
	for sx in (-1.0, 1.0):
		p = box("wire_post_%d" % int(sx), (0.10, 0.10, 1.1), (sx * 1.0, 0, 0.55), m_wood, bevel=0.012)
		parent_to(p, root)
	for i in range(3):
		coil = torus("wire_coil_%d" % i, 1.0, 0.012, (0, 0, 0.45 + i * 0.24), m_wire,
					 rot=(0, math.pi * 0.5, 0), major_seg=20, minor_seg=4)
		parent_to(coil, root)
		for j in range(5):
			x = -0.85 + j * 0.42
			spike = capsule_between("wire_barb_%d_%d" % (i, j), (x, 0, 0.45 + i * 0.24),
									(x + 0.06, 0, 0.52 + i * 0.24), 0.008, m_wire, segments=4, rings=3)
			parent_to(spike, root)
	return root


def build_turret(cfg, key):
	"""炮塔：底座 + 转台 + 炮管 + 发光感应器。"""
	size = int(cfg.get("tex_size", 128))
	m_metal = _bmat(key + "_metal", (0.32, 0.33, 0.35), "stone", size, True, 0.45)
	m_dark = _bmat(key + "_dark", (0.20, 0.21, 0.22), "stone", 96, False, 0.5)
	m_glow = _emit(key + "_glow", (0.9, 0.25, 0.12), 2.0)
	root = empty("ModelRoot", (0, 0, 0))
	base = cylinder("turret_base", 0.55, 0.48, 0.22, (0, 0, 0.11), m_dark, segments=16, smooth=True)
	parent_to(base, root)
	col = cylinder("turret_column", 0.16, 0.14, 0.55, (0, 0, 0.50), m_metal, segments=12, smooth=True)
	parent_to(col, root)
	head = box("turret_head", (0.42, 0.40, 0.30), (0, 0, 0.90), m_metal, bevel=0.025, bevel_segments=2)
	parent_to(head, root)
	barrel = cylinder("turret_barrel", 0.055, 0.045, 0.62, (0, 0.42, 0.92), m_dark,
					  rot=(math.pi * 0.5, 0, 0), segments=10)
	parent_to(barrel, root)
	eye = ellipsoid("turret_eye", 1.0, (0, 0.19, 0.98), m_glow, scale=(0.065, 0.03, 0.065),
					segments=12, rings=8)
	parent_to(eye, root)
	return root


def build_altar(cfg, key):
	"""祭坛：石台 + 立柱 + 悬浮晶体。"""
	size = int(cfg.get("tex_size", 128))
	m_stone = _bmat(key + "_stone", cfg.get("wall", (0.34, 0.32, 0.38)), "stone", size)
	m_dark = _bmat(key + "_dark", (0.22, 0.20, 0.26), "stone", 96, False)
	crystal_c = cfg.get("glow", (0.45, 0.60, 1.0))
	m_crystal = make_material(key + "_crystal", crystal_c, 0.15,
							  emission=crystal_c, emission_strength=1.8)
	root = empty("ModelRoot", (0, 0, 0))
	base = cylinder("altar_base", 0.85, 0.72, 0.24, (0, 0, 0.12), m_stone, segments=18, smooth=True)
	parent_to(base, root)
	step = cylinder("altar_step", 0.62, 0.55, 0.22, (0, 0, 0.35), m_dark, segments=16, smooth=True)
	parent_to(step, root)
	for i in range(4):
		a = math.tau * i / 4.0
		p = box("altar_pillar_%d" % i, (0.10, 0.60, 0.10),
				(math.cos(a) * 0.48, math.sin(a) * 0.48, 0.76), m_stone, bevel=0.012)
		parent_to(p, root)
	crystal = ellipsoid("altar_crystal", 1.0, (0, 0, 1.10), m_crystal,
						scale=(0.16, 0.16, 0.34), rot=(0, 0, 0.785), segments=6, rings=4)
	parent_to(crystal, root)
	return root


def build_lamp(cfg, key):
	"""路灯：立柱 + 灯头 + 发光灯罩。"""
	size = int(cfg.get("tex_size", 128))
	m_metal = _bmat(key + "_metal", (0.24, 0.24, 0.26), "stone", 96, False, 0.5)
	m_glow = _emit(key + "_glow", cfg.get("glow", (1.0, 0.82, 0.45)), 2.4)
	root = empty("ModelRoot", (0, 0, 0))
	pole = cylinder("lamp_pole", 0.07, 0.05, 2.1, (0, 0, 1.05), m_metal, segments=10, smooth=True)
	parent_to(pole, root)
	arm = capsule_between("lamp_arm", (0, 0, 2.05), (0, 0.30, 2.15), 0.035, m_metal, segments=8, rings=6)
	parent_to(arm, root)
	head = ellipsoid("lamp_head", 1.0, (0, 0.32, 2.05), m_glow, scale=(0.15, 0.15, 0.18),
					 segments=14, rings=10)
	parent_to(head, root)
	cage = torus("lamp_cage", 0.16, 0.015, (0, 0.32, 2.05), m_metal, rot=(0, math.pi * 0.5, 0),
				 major_seg=14, minor_seg=4)
	parent_to(cage, root)
	return root


def build_scanner(cfg, key):
	"""扫描仪：三脚架 + 环形天线 + 发光屏幕。"""
	size = int(cfg.get("tex_size", 128))
	m_metal = _bmat(key + "_metal", (0.30, 0.31, 0.33), "stone", size, True, 0.45)
	m_dark = _bmat(key + "_dark", (0.18, 0.19, 0.21), "stone", 96, False)
	m_glow = _emit(key + "_glow", cfg.get("glow", (0.20, 0.85, 0.90)), 2.0)
	root = empty("ModelRoot", (0, 0, 0))
	for i in range(3):
		a = math.tau * i / 3.0
		leg = capsule_between("scanner_leg_%d" % i, (0, 0, 0.0), (math.cos(a) * 0.42, math.sin(a) * 0.42, 0.9),
							  0.035, m_dark, segments=8, rings=6)
		parent_to(leg, root)
	body = cylinder("scanner_body", 0.28, 0.22, 0.24, (0, 0, 1.02), m_metal, segments=16, smooth=True)
	parent_to(body, root)
	dish = torus("scanner_dish", 0.34, 0.035, (0, 0, 1.28), m_metal, rot=(0.45, 0, 0),
				 major_seg=18, minor_seg=6)
	parent_to(dish, root)
	screen = box("scanner_screen", (0.22, 0.14, 0.03), (0, 0.24, 1.06), m_glow, bevel=0.006)
	parent_to(screen, root)
	return root


def build_training_dummy(cfg, key):
	"""训练假人：木桩 + 稻草躯干 + 横臂 + 靶心。"""
	size = int(cfg.get("tex_size", 128))
	m_wood = _bmat(key + "_wood", (0.30, 0.22, 0.14), "wood", size)
	m_straw = _bmat(key + "_straw", (0.62, 0.54, 0.32), "fur", 96, False)
	m_ring = _bmat(key + "_ring", (0.62, 0.20, 0.14), "cloth", 96, False)
	root = empty("ModelRoot", (0, 0, 0))
	pole = cylinder("dummy_pole", 0.09, 0.07, 1.2, (0, 0, 0.6), m_wood, segments=10)
	parent_to(pole, root)
	body = ellipsoid("dummy_body", 1.0, (0, 0, 1.25), m_straw, scale=(0.26, 0.20, 0.38),
					 segments=16, rings=10)
	parent_to(body, root)
	arms = cylinder("dummy_arms", 0.055, 0.055, 1.25, (0, 0, 1.38), m_wood,
					rot=(0, math.pi * 0.5, 0), segments=8)
	parent_to(arms, root)
	head = ellipsoid("dummy_head", 1.0, (0, 0, 1.74), m_straw, scale=(0.13, 0.13, 0.14),
					 segments=14, rings=10)
	parent_to(head, root)
	target = cylinder("dummy_target", 0.16, 0.16, 0.03, (0, 0.21, 1.28), m_ring,
					  rot=(math.pi * 0.5, 0, 0), segments=16)
	parent_to(target, root)
	return root


def build_greenhouse(cfg, key):
	"""温室：金属框架 + 半透光板 + 山墙屋顶 + 种植槽。"""
	size = int(cfg.get("tex_size", 128))
	w, h, d = cfg.get("size", (4.0, 2.4, 5.0))
	m_frame = _bmat(key + "_frame", (0.32, 0.34, 0.33), "stone", size, True, 0.4)
	m_glass = _bmat(key + "_glass", (0.36, 0.52, 0.50), "plain", 96, False, 0.28)
	m_soil = _bmat(key + "_soil", (0.26, 0.20, 0.14), "cloth", 96, False)
	root = empty("ModelRoot", (0, 0, 0))
	base = box("greenhouse_base", (w, d, 0.25), (0, 0, 0.125), m_frame, bevel=0.02)
	parent_to(base, root)
	glass = box("greenhouse_glass", (w * 0.96, d * 0.96, h), (0, 0, 0.25 + h * 0.5), m_glass,
				bevel=0.01)
	parent_to(glass, root)
	for sx in (-1.0, 0.0, 1.0):
		for sy in (-1.0, 1.0):
			post = box("greenhouse_post_%d_%d" % (int(sx), int(sy)), (0.10, 0.10, h),
					   (sx * w * 0.48, sy * d * 0.48, 0.25 + h * 0.5), m_frame, bevel=0.01)
			parent_to(post, root)
	_roof_gable("greenhouse_roof", w, d, 0.9, 0.20, (0, 0, 0.25 + h), m_frame)
	parent_to(bpy.context.scene.objects["greenhouse_roof"], root)
	for i in range(3):
		bed = box("greenhouse_bed_%d" % i, (w * 0.70, 0.38, 0.35),
				  (0, -d * 0.28 + i * d * 0.28, 0.42), m_soil, bevel=0.02)
		parent_to(bed, root)
	return root


def build_mill(cfg, key):
	"""风车磨坊：塔身 + 锥顶 + 四叶风车。"""
	size = int(cfg.get("tex_size", 128))
	m_stone = _bmat(key + "_stone", cfg.get("wall", (0.52, 0.48, 0.42)), "stone", size)
	m_roof = _bmat(key + "_roof", (0.30, 0.22, 0.15), "wood", size)
	m_blade = _bmat(key + "_blade", (0.62, 0.56, 0.44), "cloth", 96, False)
	root = empty("ModelRoot", (0, 0, 0))
	tower = cylinder("mill_tower", 1.10, 0.72, 3.6, (0, 0, 1.8), m_stone, segments=18, smooth=True)
	parent_to(tower, root)
	roof = cylinder("mill_roof", 0.86, 0.0, 1.2, (0, 0, 4.2), m_roof, segments=18, smooth=True)
	parent_to(roof, root)
	hub = cylinder("mill_hub", 0.14, 0.12, 0.30, (0, 1.05, 3.7), m_roof,
				   rot=(math.pi * 0.5, 0, 0), segments=10)
	parent_to(hub, root)
	for i in range(4):
		a = math.tau * i / 4.0
		blade = box("mill_blade_%d" % i, (0.16, 1.7, 0.06), (0, 0, 0), m_blade,
					bevel=0.01)
		blade.rotation_euler = (0.0, 0.0, a)
		blade.location = (math.cos(a + math.pi * 0.5) * 0.88, 1.10 + math.sin(a + math.pi * 0.5) * 0.0,
						  3.7 + math.sin(a + math.pi * 0.5) * 0.88)
		parent_to(blade, root)
	door = box("mill_door", (0.95, 0.10, 1.8), (0, 1.04, 0.95), m_roof, bevel=0.012)
	parent_to(door, root)
	return root


def build_respawn(cfg, key):
	"""复活点：石座 + 立石 + 发光符文。"""
	size = int(cfg.get("tex_size", 128))
	m_stone = _bmat(key + "_stone", (0.36, 0.36, 0.38), "stone", size)
	m_glow = _emit(key + "_glow", cfg.get("glow", (0.35, 0.85, 0.95)), 1.8)
	root = empty("ModelRoot", (0, 0, 0))
	base = cylinder("respawn_base", 0.75, 0.68, 0.18, (0, 0, 0.09), m_stone, segments=18, smooth=True)
	parent_to(base, root)
	for i in range(4):
		a = math.tau * i / 4.0
		p = box("respawn_stone_%d" % i, (0.16, 0.22, 0.55),
				(math.cos(a) * 0.55, math.sin(a) * 0.55, 0.36), m_stone,
				rot=(0, 0, a), bevel=0.015)
		parent_to(p, root)
	crystal = ellipsoid("respawn_crystal", 1.0, (0, 0, 0.85), m_glow,
						scale=(0.13, 0.13, 0.30), segments=6, rings=4)
	parent_to(crystal, root)
	return root


def build_container(cfg, key):
	"""工业容器/实验室：金属箱体 + 管线 + 发光面板。"""
	size = int(cfg.get("tex_size", 128))
	w, h, d = cfg.get("size", (2.0, 1.7, 1.4))
	m_body = _bmat(key + "_body", cfg.get("wall", (0.34, 0.36, 0.38)), "stone", size, True, 0.45)
	m_dark = _bmat(key + "_dark", (0.20, 0.21, 0.23), "stone", 96, False, 0.5)
	m_glow = _emit(key + "_glow", cfg.get("glow", (0.20, 0.85, 0.90)), 1.8)
	root = empty("ModelRoot", (0, 0, 0))
	body = box("container_body", (w, d, h), (0, 0, h * 0.5), m_body, bevel=0.03, bevel_segments=2)
	parent_to(body, root)
	for i in range(3):
		panel = box("container_panel_%d" % i, (w * 0.22, 0.04, 0.16),
					(-w * 0.28 + i * w * 0.28, d * 0.5 + 0.02, h * 0.62), m_glow, bevel=0.006)
		parent_to(panel, root)
	for i in range(2):
		pipe = cylinder("container_pipe_%d" % i, 0.06, 0.06, h * 0.8,
						(w * 0.5 + 0.10, -d * 0.2 + i * d * 0.4, h * 0.5), m_dark, segments=10)
		parent_to(pipe, root)
	vent = box("container_vent", (w * 0.5, 0.06, 0.22), (0, -d * 0.5 - 0.03, h * 0.30), m_dark,
			   bevel=0.008)
	parent_to(vent, root)
	return root


# ---- 场景物件


def build_tree(cfg, key):
	"""树木：锥形树干 + 分支 + 树冠团块（可带果实）。"""
	size = int(cfg.get("tex_size", 128))
	h = cfg.get("height", 4.5)
	trunk_r = cfg.get("trunk_r", 0.22)
	m_bark = _bmat(key + "_bark", cfg.get("bark", (0.30, 0.23, 0.16)), "wood", size)
	m_leaf = _bmat(key + "_leaf", cfg.get("leaf", (0.28, 0.42, 0.20)), "fur", size)
	m_fruit = _bmat(key + "_fruit", cfg.get("fruit", (0.55, 0.16, 0.12)), "skin", 96, False)
	root = empty("ModelRoot", (0, 0, 0))
	trunk = cylinder("tree_trunk", trunk_r, trunk_r * 0.55, h * 0.62, (0, 0, h * 0.31), m_bark,
					 segments=12, smooth=True)
	parent_to(trunk, root)
	for i in range(3):
		a = math.tau * i / 3.0 + 0.4
		br = capsule_between("tree_branch_%d" % i, (0, 0, h * 0.52),
							 (math.cos(a) * 0.65, math.sin(a) * 0.65, h * 0.72), 0.08, m_bark,
							 segments=8, rings=6)
		parent_to(br, root)
	rnd = random.Random(_hash_seed(key))
	blobs = int(cfg.get("blobs", 6))
	for i in range(blobs):
		a = math.tau * i / max(blobs - 1, 1)
		rr = 0.95 + rnd.random() * 0.35
		loc = (math.cos(a) * 0.55 * (0.5 + rnd.random() * 0.5),
			   math.sin(a) * 0.55 * (0.5 + rnd.random() * 0.5),
			   h * (0.68 + rnd.random() * 0.18))
		blob = ellipsoid("tree_leaf_%d" % i, 1.0, loc, m_leaf,
						 scale=(rr, rr, rr * 0.85), segments=16, rings=10)
		parent_to(blob, root)
	if cfg.get("fruit"):
		for i in range(7):
			a = math.tau * i / 7.0
			f = ellipsoid("tree_fruit_%d" % i, 1.0,
						  (math.cos(a) * 0.62, math.sin(a) * 0.62, h * 0.66 + rnd.random() * 0.25),
						  m_fruit, scale=(0.075, 0.075, 0.075), segments=10, rings=8)
			parent_to(f, root)
	return root


def build_stump(cfg, key):
	"""树桩：矮圆柱 + 树皮 + 年轮顶面 + 根须。"""
	size = int(cfg.get("tex_size", 128))
	m_bark = _bmat(key + "_bark", (0.30, 0.23, 0.16), "wood", size)
	m_top = _bmat(key + "_top", (0.55, 0.44, 0.30), "wood", 96, False)
	root = empty("ModelRoot", (0, 0, 0))
	stump = cylinder("stump_body", 0.34, 0.30, 0.45, (0, 0, 0.225), m_bark, segments=14, smooth=True)
	parent_to(stump, root)
	top = cylinder("stump_top", 0.31, 0.31, 0.03, (0, 0, 0.455), m_top, segments=14)
	parent_to(top, root)
	ring = torus("stump_ring", 0.20, 0.012, (0, 0, 0.47), m_top, major_seg=16, minor_seg=4)
	parent_to(ring, root)
	for i in range(4):
		a = math.tau * i / 4.0 + 0.3
		rt = capsule_between("stump_root_%d" % i, (0, 0, 0.12),
							 (math.cos(a) * 0.5, math.sin(a) * 0.5, 0.02), 0.055, m_bark,
							 segments=8, rings=6)
		parent_to(rt, root)
	return root


def build_log(cfg, key):
	"""倒木：横放原木 + 断面年轮 + 枝桠。"""
	size = int(cfg.get("tex_size", 128))
	m_bark = _bmat(key + "_bark", (0.30, 0.23, 0.16), "wood", size)
	m_top = _bmat(key + "_top", (0.55, 0.44, 0.30), "wood", 96, False)
	root = empty("ModelRoot", (0, 0, 0))
	body = cylinder("log_body", 0.26, 0.24, 1.5, (0, 0, 0.26), m_bark,
					rot=(0, math.pi * 0.5, 0), segments=14, smooth=True)
	parent_to(body, root)
	for sx in (-1.0, 1.0):
		end = cylinder("log_end_%d" % int(sx), 0.245, 0.245, 0.02, (sx * 0.755, 0, 0.26), m_top,
					   rot=(0, math.pi * 0.5, 0), segments=14)
		parent_to(end, root)
	branch = capsule_between("log_branch", (0.25, 0, 0.32), (0.55, 0.18, 0.52), 0.07, m_bark,
							 segments=8, rings=6)
	parent_to(branch, root)
	return root


def build_rock(cfg, key):
	"""岩石：2~4 个不规则椭球叠合，可带水/矿脉色。"""
	size = int(cfg.get("tex_size", 128))
	m = _bmat(key + "_rock", cfg.get("color", (0.38, 0.38, 0.39)), "stone", size,
			  cfg.get("normal", True))
	m_dark = _bmat(key + "_dark", cfg.get("color_dark", (0.28, 0.28, 0.29)), "stone", 96, False)
	root = empty("ModelRoot", (0, 0, 0))
	count = int(cfg.get("count", 3))
	scale = cfg.get("scale", 1.0)
	rnd = random.Random(_hash_seed(key))
	for i in range(count):
		r = (0.30 + rnd.random() * 0.22) * scale
		loc = ((rnd.random() - 0.5) * 0.6 * scale, (rnd.random() - 0.5) * 0.6 * scale,
			   r * (0.55 + rnd.random() * 0.25))
		ob = ellipsoid("rock_%d" % i, 1.0, loc, m if i % 2 == 0 else m_dark,
					   scale=(r, r * (0.8 + rnd.random() * 0.5), r * (0.6 + rnd.random() * 0.3)),
					   rot=(rnd.random() * 0.3, rnd.random() * 0.3, rnd.random() * 3.0),
					   segments=14, rings=10)
		parent_to(ob, root)
	if cfg.get("crystal"):
		m_cr = make_material(key + "_crystal", cfg["crystal"], 0.2,
							 emission=cfg["crystal"], emission_strength=1.2)
		for i in range(4):
			a = math.tau * i / 4.0
			c = capsule_between("rock_crystal_%d" % i,
								(math.cos(a) * 0.18, math.sin(a) * 0.18, 0.22),
								(math.cos(a) * 0.30, math.sin(a) * 0.30, 0.52),
								0.05, m_cr, segments=6, rings=4)
			parent_to(c, root)
	return root


def build_bush(cfg, key):
	"""灌木：叶团 + 可选浆果 + 枯枝/纤维枝束（小灌木可采木材与纤维）。"""
	size = int(cfg.get("tex_size", 128))
	m_leaf = _bmat(key + "_leaf", cfg.get("leaf", (0.26, 0.40, 0.20)), "fur", size)
	m_berry = _bmat(key + "_berry", cfg.get("berry", (0.52, 0.16, 0.22)), "skin", 96, False)
	root = empty("ModelRoot", (0, 0, 0))
	for i in range(4):
		a = math.tau * i / 4.0
		b = ellipsoid("bush_leaf_%d" % i, 1.0, (math.cos(a) * 0.18, math.sin(a) * 0.18, 0.24),
					  m_leaf, scale=(0.28, 0.28, 0.24), segments=14, rings=10)
		parent_to(b, root)
	if cfg.get("berries", True):
		for i in range(8):
			a = math.tau * i / 8.0
			b = ellipsoid("bush_berry_%d" % i, 1.0,
						  (math.cos(a) * 0.30, math.sin(a) * 0.30, 0.22 + (i % 3) * 0.07),
						  m_berry, scale=(0.035, 0.035, 0.035), segments=8, rings=6)
			parent_to(b, root)
	twigs = int(cfg.get("twigs", 0))
	if twigs > 0:
		m_twig = _bmat(key + "_twig", cfg.get("twig", (0.38, 0.28, 0.17)), "wood", 96, False)
		for i in range(twigs):
			a = math.tau * i / twigs + 0.35
			base = (math.cos(a) * 0.16, math.sin(a) * 0.16, 0.20)
			mid = (math.cos(a) * 0.30, math.sin(a) * 0.30, 0.34 + 0.03 * (i % 3))
			tip = (math.cos(a) * 0.36, math.sin(a) * 0.36, 0.46 + 0.05 * (i % 4))
			parent_to(limb("bush_twig_a_%d" % i, base, mid, 0.016, 0.010, m_twig,
						   segments=6), root)
			parent_to(limb("bush_twig_b_%d" % i, mid, tip, 0.010, 0.004, m_twig,
						   segments=6), root)
	tufts = int(cfg.get("tufts", 0))
	if tufts > 0:
		m_fiber = _bmat(key + "_fiber", cfg.get("fiber", (0.66, 0.60, 0.36)), "fur", 96, False)
		for i in range(tufts):
			a = math.tau * i / tufts + 0.15
			base = (math.cos(a) * 0.10, math.sin(a) * 0.10, 0.22)
			rr = 0.30 + 0.04 * (i % 3)
			tip = (math.cos(a) * rr, math.sin(a) * rr, 0.40 + 0.06 * (i % 4))
			parent_to(limb("bush_fiber_%d" % i, base, tip, 0.010, 0.002, m_fiber,
						   segments=6), root)
	return root


def build_flower(cfg, key):
	"""花：茎 + 叶 + 花瓣环 + 花心（向日葵为大花头）。"""
	size = int(cfg.get("tex_size", 96))
	petal_c = cfg.get("petal", (0.88, 0.72, 0.20))
	m_stem = _bmat(key + "_stem", (0.24, 0.36, 0.16), "plain", 96, False)
	m_petal = _bmat(key + "_petal", petal_c, "cloth", 96, False)
	m_heart = _bmat(key + "_heart", cfg.get("heart", (0.42, 0.28, 0.12)), "cloth", 96, False)
	root = empty("ModelRoot", (0, 0, 0))
	height = cfg.get("height", 0.42)
	stem = cylinder("flower_stem", 0.014, 0.011, height, (0, 0, height * 0.5), m_stem, segments=8)
	parent_to(stem, root)
	for i in range(3):
		a = 1.2 + i * 2.1
		leaf = ellipsoid("flower_leaf_%d" % i, 1.0,
						 (math.cos(a) * 0.055, math.sin(a) * 0.055, height * (0.24 + i * 0.16)),
						 m_stem, scale=(0.085, 0.032, 0.014),
						 rot=(0.25, 0.35, a), segments=10, rings=6)
		parent_to(leaf, root)
	petals = int(cfg.get("petals", 7))
	pr = cfg.get("petal_r", 0.07)
	for i in range(petals):
		a = math.tau * i / petals
		p = ellipsoid("flower_petal_%d" % i, 1.0,
					  (math.cos(a) * pr * 0.6, math.sin(a) * pr * 0.6, height + 0.01),
					  m_petal, scale=(pr * 0.5, pr * 0.28, 0.012), rot=(0, 0, a),
					  segments=10, rings=6)
		parent_to(p, root)
	heart = ellipsoid("flower_heart", 1.0, (0, 0, height + 0.02), m_heart,
					  scale=(pr * 0.40, pr * 0.40, pr * 0.22), segments=12, rings=8)
	parent_to(heart, root)
	return root


def build_mushroom(cfg, key):
	"""蘑菇：菌柄 + 伞盖 + 斑点。"""
	size = int(cfg.get("tex_size", 96))
	m_stem = _bmat(key + "_stem", (0.72, 0.68, 0.58), "bone", 96, False)
	m_cap = _bmat(key + "_cap", cfg.get("cap", (0.62, 0.24, 0.16)), "skin", size)
	m_spot = _bmat(key + "_spot", cfg.get("spot", (0.85, 0.82, 0.72)), "plain", 96, False)
	root = empty("ModelRoot", (0, 0, 0))
	h = cfg.get("height", 0.20)
	stem = cylinder("mushroom_stem", 0.045, 0.055, h, (0, 0, h * 0.5), m_stem, segments=10, smooth=True)
	parent_to(stem, root)
	cap = ellipsoid("mushroom_cap", 1.0, (0, 0, h), m_cap,
					scale=(0.17, 0.17, 0.10), segments=16, rings=10)
	parent_to(cap, root)
	for i in range(5):
		a = math.tau * i / 5.0
		s = ellipsoid("mushroom_spot_%d" % i, 1.0,
					  (math.cos(a) * 0.09, math.sin(a) * 0.09, h + 0.075),
					  m_spot, scale=(0.025, 0.025, 0.010), segments=8, rings=6)
		parent_to(s, root)
	return root


def build_crop(cfg, key):
	"""作物植株：茎叶 + 成熟果实（按作物类型换色/换形）。"""
	size = int(cfg.get("tex_size", 96))
	m_stem = _bmat(key + "_stem", cfg.get("stem", (0.26, 0.40, 0.18)), "fur", 96, False)
	m_leaf = _bmat(key + "_leaf", cfg.get("leaf", (0.30, 0.46, 0.20)), "fur", 96, False)
	fruit_c = cfg.get("fruit", (0.62, 0.24, 0.16))
	m_fruit = _bmat(key + "_fruit", fruit_c, cfg.get("fruit_style", "skin"), 96, False)
	if cfg.get("glow"):
		m_fruit = make_material(key + "_fruit_glow", fruit_c, 0.4,
								emission=fruit_c, emission_strength=cfg["glow"])
	root = empty("ModelRoot", (0, 0, 0))
	h = cfg.get("height", 0.6)
	stem = cylinder("crop_stem", 0.02, 0.014, h, (0, 0, h * 0.5), m_stem, segments=8)
	parent_to(stem, root)
	leaves = int(cfg.get("leaves", 4))
	for i in range(leaves):
		a = math.tau * i / max(leaves, 1)
		l = ellipsoid("crop_leaf_%d" % i, 1.0,
					  (math.cos(a) * 0.12, math.sin(a) * 0.12, h * (0.35 + 0.12 * (i % 3))),
					  m_leaf, scale=(0.13, 0.05, 0.02), rot=(0, 0, a), segments=10, rings=6)
		parent_to(l, root)
	fruits = int(cfg.get("fruits", 3))
	shape = cfg.get("fruit_shape", "berry")
	for i in range(fruits):
		a = math.tau * i / max(fruits, 1) + 0.5
		fx = math.cos(a) * cfg.get("fruit_r", 0.10)
		fy = math.sin(a) * cfg.get("fruit_r", 0.10)
		fz = h * (0.55 + 0.15 * (i % 2))
		if shape == "berry":
			f = ellipsoid("crop_fruit_%d" % i, 1.0, (fx, fy, fz), m_fruit,
						  scale=(0.035, 0.035, 0.035), segments=10, rings=8)
		elif shape == "pod":
			f = ellipsoid("crop_fruit_%d" % i, 1.0, (fx, fy, fz), m_fruit,
						  scale=(0.035, 0.020, 0.075), rot=(0.3, 0, a), segments=10, rings=8)
		elif shape == "spike":
			f = cylinder("crop_fruit_%d" % i, 0.045, 0.0, 0.18, (fx, fy, fz), m_fruit,
						 segments=8)
		elif shape == "flower":
			for k in range(5):
				pa = math.tau * k / 5.0
				p = ellipsoid("crop_petal_%d_%d" % (i, k), 1.0,
							  (fx + math.cos(pa) * 0.05, fy + math.sin(pa) * 0.05, fz),
							  m_fruit, scale=(0.045, 0.022, 0.010), rot=(0, 0, pa),
							  segments=8, rings=6)
				parent_to(p, root)
			continue
		else:
			f = ellipsoid("crop_fruit_%d" % i, 1.0, (fx, fy, fz), m_fruit,
						  scale=(0.055, 0.055, 0.050), segments=12, rings=8)
		parent_to(f, root)
	return root


# ---------------------------------------------------------------- 建筑 / 物件配方

def build_market_stall(cfg, key):
	"""集市摊位：木制柜台 + 四柱 + 条纹遮阳篷 + 货箱 + 吊灯 + 招牌。"""
	size = int(cfg.get("tex_size", 160))
	m_wood = _bmat(key + "_wood", cfg.get("wood", (0.46, 0.33, 0.20)), "wood", size)
	m_wood_d = _bmat(key + "_wood_d", (0.34, 0.24, 0.14), "wood", max(96, size // 2))
	m_cloth_a = _bmat(key + "_cloth_a", cfg.get("cloth_a", (0.66, 0.22, 0.16)), "cloth", size)
	m_cloth_b = _bmat(key + "_cloth_b", cfg.get("cloth_b", (0.86, 0.80, 0.68)), "cloth", size)
	m_produce = _bmat(key + "_produce", (0.78, 0.52, 0.20), "skin", 96, False)
	m_green = _bmat(key + "_green", (0.36, 0.56, 0.26), "fur", 96, False)
	m_glow = _emit(key + "_lamp", (1.0, 0.78, 0.36), 1.8)
	root = empty("ModelRoot", (0, 0, 0))
	counter = box("stall_counter", (2.6, 0.82, 0.92), (0, 0, 0.46), m_wood, bevel=0.017, bevel_segments=2)
	parent_to(counter, root)
	top = box("stall_top", (2.78, 1.0, 0.07), (0, 0, 0.955), m_wood_d, bevel=0.012, bevel_segments=2)
	parent_to(top, root)
	for i in range(6):
		x = -1.1 + i * 0.44
		plank = box("stall_plank_%d" % i, (0.055, 0.86, 0.86), (x, 0, 0.47), m_wood_d, bevel=0.008)
		parent_to(plank, root)
	for sx in (-1.0, 1.0):
		for sy in (-1.0, 1.0):
			post = box("stall_post_%d_%d" % (int(sx), int(sy)), (0.11, 0.11, 2.45),
					   (sx * 1.25, sy * 0.42, 1.225), m_wood, bevel=0.012, bevel_segments=2)
			parent_to(post, root)
	stripes = 8
	width = 2.95
	for i in range(stripes):
		x = -width * 0.5 + width * (i + 0.5) / stripes
		mat = m_cloth_a if i % 2 == 0 else m_cloth_b
		strip = box("stall_awning_%d" % i, (width / stripes + 0.01, 1.55, 0.035),
					(x, 0.08, 2.30), mat, rot=(0.34, 0, 0), bevel=0.004, smooth=True)
		parent_to(strip, root)
	front_drop = box("stall_awning_front", (width + 0.06, 0.05, 0.32), (0, 0.82, 1.98), m_cloth_a, bevel=0.004)
	parent_to(front_drop, root)
	crate = box("stall_crate", (0.62, 0.5, 0.36), (-0.78, -0.05, 1.12), m_wood_d, bevel=0.012)
	parent_to(crate, root)
	for i in range(4):
		a = i * 1.57 + 0.4
		item = ellipsoid("stall_goods_%d" % i, 1.0,
						 (-0.78 + math.cos(a) * 0.14, -0.05 + math.sin(a) * 0.10, 1.36),
						 m_produce if i % 2 == 0 else m_green,
						 scale=(0.13, 0.13, 0.11), segments=12, rings=8)
		parent_to(item, root)
	basket = cylinder("stall_basket", 0.22, 0.28, 0.22, (0.62, 0.02, 1.15), m_wood_d, segments=14)
	parent_to(basket, root)
	for i in range(5):
		a = math.tau * i / 5.0
		g = ellipsoid("stall_basket_goods_%d" % i, 1.0,
					  (0.62 + math.cos(a) * 0.11, 0.02 + math.sin(a) * 0.11, 1.29),
					  m_green, scale=(0.09, 0.09, 0.085), segments=10, rings=6)
		parent_to(g, root)
	lamp_rope = cylinder("stall_lamp_rope", 0.012, 0.012, 0.35, (0.3, 0.15, 2.28), m_wood_d, segments=6)
	parent_to(lamp_rope, root)
	lamp = ellipsoid("stall_lamp", 1.0, (0.3, 0.15, 2.06), m_glow, scale=(0.09, 0.09, 0.11), segments=12, rings=8)
	parent_to(lamp, root)
	sign_board = box("stall_sign", (1.0, 0.045, 0.34), (0, -0.49, 1.82), m_wood_d, bevel=0.01)
	parent_to(sign_board, root)
	return root


def build_cactus(cfg, key):
	"""仙人掌：主柱 + 侧臂 + 棱脊/刺 + 花。"""
	size = int(cfg.get("tex_size", 128))
	m_green = _bmat(key + "_green", cfg.get("color", (0.26, 0.46, 0.28)), "fur", size)
	m_rib = _bmat(key + "_rib", (0.18, 0.34, 0.20), "fur", max(96, size // 2))
	m_spine = _bmat(key + "_spine", (0.86, 0.78, 0.52), "plain", 64, False)
	m_flower = _emit(key + "_flower", (0.92, 0.42, 0.52), 0.25)
	root = empty("ModelRoot", (0, 0, 0))
	h = cfg.get("height", 2.0)
	r = cfg.get("radius", 0.24)
	trunk = cylinder("cactus_trunk", r * 1.1, r, h, (0, 0, h * 0.5), m_green, segments=18, smooth=True)
	parent_to(trunk, root)
	ribs = 8
	for i in range(ribs):
		a = math.tau * i / ribs
		rb = capsule_between("cactus_rib_%d" % i, (math.cos(a) * r * 0.98, math.sin(a) * r * 0.98, 0.08),
							 (math.cos(a) * r * 0.92, math.sin(a) * r * 0.92, h * 0.96),
							 r * 0.24, m_rib, segments=8, rings=6)
		parent_to(rb, root)
		for j in range(4):
			z = h * (0.18 + j * 0.22)
			sp = capsule_between("cactus_spine_%d_%d" % (i, j),
								 (math.cos(a) * r, math.sin(a) * r, z),
								 (math.cos(a) * (r + 0.16), math.sin(a) * (r + 0.16), z + 0.03),
								 0.018, m_spine, segments=5, rings=4)
			parent_to(sp, root)
	for side in (-1.0, 1.0):
		arm_z = h * (0.45 if side < 0 else 0.62)
		side_tube = capsule_between("cactus_arm_h_%d" % int(side),
									(side * r * 0.8, 0, arm_z),
									(side * (r + 0.36), 0, arm_z), r * 0.50, m_green, segments=12, rings=8)
		parent_to(side_tube, root)
		arm_h = h * (0.22 if side < 0 else 0.30)
		up_tube = cylinder("cactus_arm_v_%d" % int(side), r * 0.54, r * 0.45, arm_h,
						   (side * (r + 0.40), 0, arm_z + arm_h * 0.5), m_green, segments=14, smooth=True)
		parent_to(up_tube, root)
		cap_ball = ellipsoid("cactus_arm_cap_%d" % int(side), r * 0.45,
							 (side * (r + 0.40), 0, arm_z + arm_h), m_green, scale=(1, 1, 0.45),
							 segments=12, rings=8)
		parent_to(cap_ball, root)
	for i in range(3):
		a = math.tau * i / 3.0
		fl = ellipsoid("cactus_flower_%d" % i, 1.0,
					   (math.cos(a) * 0.10, math.sin(a) * 0.10, h + 0.02),
					   m_flower, scale=(0.09, 0.09, 0.055), segments=12, rings=8)
		parent_to(fl, root)
	return root


def build_palm_tree(cfg, key):
	"""棕榈/椰子树：弧形分节树干 + 羽状叶冠 + 椰子。"""
	size = int(cfg.get("tex_size", 128))
	m_bark = _bmat(key + "_bark", cfg.get("bark", (0.44, 0.34, 0.22)), "wood", size)
	m_bark_d = _bmat(key + "_bark_d", (0.30, 0.23, 0.15), "wood", max(96, size // 2))
	m_leaf = _bmat(key + "_leaf", cfg.get("leaf", (0.22, 0.44, 0.20)), "fur", size)
	m_coco = _bmat(key + "_coconut", (0.36, 0.24, 0.14), "wood", 96, False)
	root = empty("ModelRoot", (0, 0, 0))
	h = cfg.get("height", 4.6)
	segs = 10
	pts = []
	for i in range(segs + 1):
		t = i / float(segs)
		pts.append(Vector((math.sin(t * 1.15) * 0.55, 0, h * t)))
	for i in range(segs):
		a, b = pts[i], pts[i + 1]
		r0 = 0.20 * (1.0 - i / float(segs) * 0.45) + 0.05
		r1 = 0.20 * (1.0 - (i + 1) / float(segs) * 0.45) + 0.05
		seg = limb("palm_trunk_%d" % i, a, b, r0, r1, m_bark if i % 2 == 0 else m_bark_d, segments=12)
		parent_to(seg, root)
		ring = torus("palm_ring_%d" % i, r1 * 1.02, 0.026, (b.x, b.y, b.z), m_bark_d, major_seg=14, minor_seg=5)
		parent_to(ring, root)
	top = pts[-1]
	for i in range(9):
		a = math.tau * i / 9.0
		droop = 0.45 + 0.25 * (i % 3)
		length = 2.1 + 0.25 * ((i * 7) % 3)
		tip = Vector((top.x + math.cos(a) * length, top.y + math.sin(a) * length, top.z + 0.35 - droop))
		rachis = capsule_between("palm_rachis_%d" % i, (top.x, top.y, top.z + 0.15),
								 (tip.x, tip.y, tip.z), 0.035, m_leaf, segments=8, rings=6)
		parent_to(rachis, root)
		for k in range(1, 7):
			t = k / 7.0
			p = top.lerp(tip, t) + Vector((0, 0, math.sin(t * math.pi) * 0.28))
			side_dir = Vector((-math.sin(a), math.cos(a), 0))
			leaflet_len = 0.62 * (1.0 - t * 0.55)
			for sd in (-1.0, 1.0):
				end = p + side_dir * sd * leaflet_len + Vector((0, 0, -0.16 - t * 0.18))
				lf = ellipsoid("palm_leaflet_%d_%d_%d" % (i, k, int(sd)), 1.0,
							   ((p.x + end.x) * 0.5, (p.y + end.y) * 0.5, (p.z + end.z) * 0.5),
							   m_leaf, scale=(0.06, leaflet_len * 0.55, 0.025),
							   rot=(0.0, 0.35, a + sd * 1.2), segments=8, rings=5)
				parent_to(lf, root)
	for i in range(3):
		a = math.tau * i / 3.0 + 0.4
		coco = ellipsoid("palm_coconut_%d" % i, 1.0,
						 (top.x + math.cos(a) * 0.26, top.y + math.sin(a) * 0.26, top.z - 0.12),
						 m_coco, scale=(0.13, 0.13, 0.17), segments=12, rings=8)
		parent_to(coco, root)
	return root


def build_pine_tree(cfg, key):
	"""松树：锥形树干 + 多层针叶树冠。"""
	size = int(cfg.get("tex_size", 128))
	m_bark = _bmat(key + "_bark", (0.33, 0.24, 0.16), "wood", size)
	m_needle = _bmat(key + "_needle", cfg.get("leaf", (0.16, 0.34, 0.20)), "fur", size)
	m_needle_d = _bmat(key + "_needle_d", cfg.get("leaf_dark", (0.11, 0.26, 0.16)), "fur", max(96, size // 2))
	root = empty("ModelRoot", (0, 0, 0))
	h = cfg.get("height", 5.4)
	trunk = cylinder("pine_trunk", 0.22, 0.10, h * 0.92, (0, 0, h * 0.46), m_bark, segments=12, smooth=True)
	parent_to(trunk, root)
	tiers = cfg.get("tiers", 6)
	for i in range(tiers):
		t = i / float(max(tiers - 1, 1))
		z = h * (0.26 + t * 0.68)
		r0 = 1.30 * (1.0 - t * 0.78)
		tier_h = 1.10 * (1.0 - t * 0.35)
		m = m_needle if i % 2 == 0 else m_needle_d
		cone = cylinder("pine_tier_%d" % i, r0, 0.05, tier_h, (0, 0, z), m, segments=16,
						bevel=0.0, smooth=False)
		parent_to(cone, root)
		for k in range(7):
			a = math.tau * (k / 7.0 + i * 0.13)
			blob = ellipsoid("pine_tier_blob_%d_%d" % (i, k), 1.0,
							 (math.cos(a) * r0 * 0.72, math.sin(a) * r0 * 0.72, z - tier_h * 0.46),
							 m, scale=(r0 * 0.30, r0 * 0.30, tier_h * 0.30),
							 segments=10, rings=7)
			parent_to(blob, root)
	return root


def build_ore_rock(cfg, key):
	"""金属矿脉：基岩块 + 金属矿结核。"""
	base = build_rock({"color": cfg.get("rock", (0.36, 0.35, 0.36)),
					   "color_dark": cfg.get("rock_dark", (0.27, 0.26, 0.27)),
					   "scale": cfg.get("scale", 1.35), "count": 4, "tex_size": 144}, key)
	ore_col = cfg.get("ore", (0.78, 0.44, 0.20))
	m_ore = make_material(key + "_ore", ore_col, 0.34, 0.78, emission=ore_col, emission_strength=0.25)
	m_ore2 = make_material(key + "_ore2", (0.55, 0.30, 0.14), 0.42, 0.65)
	rnd = random.Random(_hash_seed(key) + 13)
	for i in range(9):
		a = rnd.random() * math.tau
		rr = 0.25 + rnd.random() * 0.42
		z = 0.18 + rnd.random() * 0.65
		n = ellipsoid("ore_nodule_%d" % i, 1.0,
					  (math.cos(a) * rr, math.sin(a) * rr, z),
					  m_ore if i % 3 != 0 else m_ore2,
					  scale=(0.10 + rnd.random() * 0.06, 0.09 + rnd.random() * 0.05, 0.08 + rnd.random() * 0.06),
					  segments=10, rings=7)
		parent_to(n, base)
	return base


def build_seashell(cfg, key):
	"""扇贝贝壳：扇形外壳 + 放射肋 + 铰合部。"""
	size = int(cfg.get("tex_size", 128))
	m_shell = _bmat(key + "_shell", cfg.get("color", (0.90, 0.78, 0.68)), "stone", size)
	m_rib = _bmat(key + "_rib", cfg.get("rib", (0.80, 0.60, 0.52)), "stone", 96, False)
	m_in = _bmat(key + "_in", (0.96, 0.90, 0.84), "skin", 96, False)
	root = empty("ModelRoot", (0, 0, 0))
	s = cfg.get("scale", 1.0)
	hull = ellipsoid("shell_body", 1.0, (0, 0, 0.10 * s), m_shell,
					 scale=(0.34 * s, 0.16 * s, 0.30 * s), segments=20, rings=12)
	parent_to(hull, root)
	for i in range(7):
		a = -0.95 + 1.9 * i / 6.0
		rib = capsule_between("shell_rib_%d" % i, (0, 0, 0.05 * s),
							  (math.sin(a) * 0.34 * s, math.cos(a) * 0.11 * s,
							   0.10 * s + math.cos(a) * 0.26 * s),
							  0.026 * s, m_rib, segments=8, rings=5)
		parent_to(rib, root)
	hinge = ellipsoid("shell_hinge", 1.0, (0, 0, 0.05 * s), m_rib,
					  scale=(0.11 * s, 0.10 * s, 0.07 * s), segments=12, rings=8)
	parent_to(hinge, root)
	return root


def build_scorpion(cfg, key):
	"""沙漠蝎：甲壳躯干 + 双螯 + 8 步足 + 卷曲尾刺。"""
	size = int(cfg.get("tex_size", 128))
	m_body = _bmat(key + "_body", cfg.get("color", (0.32, 0.26, 0.20)), "stone", size)
	m_dark = _bmat(key + "_dark", (0.20, 0.17, 0.14), "stone", 96, False)
	m_sting = _emit(key + "_sting", (0.80, 0.45, 0.12), 0.6)
	root = empty("ModelRoot", (0, 0, 0))
	body = ellipsoid("scorp_body", 1.0, (0, 0, 0.17), m_body, scale=(0.16, 0.24, 0.11), segments=18, rings=12)
	parent_to(body, root)
	head = ellipsoid("scorp_head", 1.0, (0, 0.24, 0.14), m_dark, scale=(0.12, 0.12, 0.08), segments=14, rings=10)
	parent_to(head, root)
	for side in (-1.0, 1.0):
		arm = capsule_between("scorp_arm_%d" % int(side), (side * 0.12, 0.22, 0.14),
							  (side * 0.28, 0.42, 0.12), 0.045, m_body, segments=10, rings=6)
		parent_to(arm, root)
		claw = ellipsoid("scorp_claw_%d" % int(side), 1.0, (side * 0.32, 0.55, 0.12), m_dark,
						 scale=(0.10, 0.14, 0.07), rot=(0, 0, side * -0.5), segments=14, rings=8)
		parent_to(claw, root)
		for f in range(2):
			pincer = capsule_between("scorp_pincer_%d_%d" % (int(side), f),
									 (side * (0.32 + f * 0.05), 0.62, 0.12),
									 (side * (0.28 + f * 0.08), 0.74, 0.11),
									 0.026, m_dark, segments=8, rings=5)
			parent_to(pincer, root)
	for side in (-1.0, 1.0):
		for i in range(4):
			y = -0.12 + i * 0.11
			foot = Vector((side * (0.34 + 0.02 * i), y - 0.02, 0.02))
			seg = capsule_between("scorp_leg_%d_%d" % (int(side), i),
								  (side * 0.12, y, 0.14), foot, 0.028, m_dark, segments=8, rings=5)
			parent_to(seg, root)
	tail_pts = [(0, -0.24, 0.16), (0, -0.36, 0.24), (0, -0.44, 0.36), (0, -0.46, 0.50),
				(0, -0.40, 0.62), (0, -0.28, 0.68)]
	for i in range(len(tail_pts) - 1):
		a = Vector(tail_pts[i])
		b = Vector(tail_pts[i + 1])
		seg = limb("scorp_tail_%d" % i, a, b, 0.075 - i * 0.007, 0.068 - i * 0.007,
				   m_body if i % 2 == 0 else m_dark, segments=12)
		parent_to(seg, root)
	sting = capsule_between("scorp_sting", (0, -0.28, 0.68), (0, -0.16, 0.80), 0.028, m_sting,
							segments=8, rings=5)
	parent_to(sting, root)
	return root


BUILDING_RECIPES = {
	"campfire": (build_campfire, {}),
	"chest": (build_chest, {}),
	"door": (build_panel, dict(size=(1.0, 2.1, 0.10), flat=True, wall=(0.34, 0.24, 0.15),
							  door=(0.86, 1.98))),
	"floor": (build_panel, dict(size=(0.98, 0.12, 0.98), flat=True, wall=(0.44, 0.34, 0.22))),
	"respawn_point": (build_respawn, dict(glow=(0.35, 0.85, 0.95))),
	"stove": (build_stove, dict(size=(1.4, 1.3, 1.3))),
	"wall": (build_panel, dict(size=(0.98, 2.2, 0.20), wall=(0.42, 0.32, 0.21))),
	"workbench": (build_table, dict(size=(1.8, 0.9, 0.9))),
	"barn": (build_house, dict(size=(5.2, 3.6, 7.0), wall=(0.46, 0.17, 0.13),
							   roof=(0.22, 0.19, 0.17), trim=(0.82, 0.78, 0.70),
							   roof_h=2.4, door=(1.8, 2.5), windows=2, tex_size=160)),
	"chicken_coop": (build_pen, dict(size=(3.0, 3.0), hutch=(1.4, 0.9, 1.2),
									 wall=(0.48, 0.36, 0.22))),
	"fence": (build_fence, {}),
	"fence_wood": (build_fence_post, dict(span=1.0, height=1.05, post=0.09, wall=(0.47, 0.34, 0.20))),
	"kitchen": (build_house, dict(size=(4.4, 2.8, 4.0), wall=(0.56, 0.45, 0.31),
								  roof=(0.30, 0.21, 0.14), trim=(0.36, 0.26, 0.16),
								  roof_h=1.4, door=(1.0, 2.0), windows=2, chimney=True,
								  awning=True)),
	"mill": (build_mill, dict(wall=(0.54, 0.50, 0.44))),
	"pigsty": (build_pen, dict(size=(3.6, 3.0), wall=(0.40, 0.30, 0.20))),
	"rabbit_hutch": (build_pen, dict(size=(2.0, 2.2), hutch=(1.2, 0.8, 1.0),
									 wall=(0.44, 0.33, 0.20))),
	"scarecrow": (build_scarecrow, {}),
	"sheep_pen": (build_pen, dict(size=(4.0, 4.0), wall=(0.46, 0.35, 0.22))),
	"silo": (build_silo, dict(radius=1.10, height=3.6, wall=(0.52, 0.50, 0.46),
							  roof=(0.32, 0.33, 0.35), trim=(0.32, 0.32, 0.32))),
	"house": (build_house, dict(size=(5.0, 3.4, 4.6), wall=(0.62, 0.55, 0.44),
							   roof=(0.36, 0.20, 0.14), trim=(0.34, 0.25, 0.16), roof_h=1.8,
							   door=(1.2, 2.1), windows=3, chimney=True, awning=True, tex_size=192)),
	"market_stall": (build_market_stall, dict(tex_size=160)),
	"well": (build_well, dict(tex_size=160)),
	"defense_wall": (build_panel, dict(size=(0.98, 2.6, 0.40), wall=(0.34, 0.36, 0.37),
									   style="stone", spikes=4)),
	"greenhouse": (build_greenhouse, dict(size=(4.2, 2.4, 5.0))),
	"mood_lamp": (build_lamp, dict(glow=(1.0, 0.80, 0.45))),
	"purification_station": (build_container, dict(size=(1.8, 1.6, 1.2),
												   wall=(0.36, 0.38, 0.40), glow=(0.25, 0.75, 0.95))),
	"shelter": (build_house, dict(size=(4.0, 2.6, 3.6), wall=(0.40, 0.40, 0.38),
								  roof=(0.26, 0.26, 0.28), trim=(0.26, 0.27, 0.28),
								  roof_h=1.2, door=(1.0, 1.9), windows=1)),
	"core_lab": (build_container, dict(size=(2.4, 2.0, 1.8), wall=(0.34, 0.37, 0.40),
									   glow=(0.20, 0.85, 0.95))),
	"core_storage": (build_container, dict(size=(1.8, 1.6, 1.4), wall=(0.38, 0.34, 0.40),
										   glow=(0.65, 0.45, 0.95))),
	"energy_altar": (build_altar, dict(wall=(0.34, 0.32, 0.40), glow=(0.45, 0.70, 1.0))),
	"scanner": (build_scanner, dict(glow=(0.20, 0.85, 0.90))),
	"training_ground": (build_training_dummy, {}),
	"barbed_wire": (build_barbed_wire, {}),
	"barricade": (build_barricade, {}),
	"lab_table": (build_table, dict(size=(1.8, 0.95, 0.9), wall=(0.34, 0.34, 0.36),
									beakers=[(0.35, 0.85, 0.45), (0.30, 0.60, 0.95),
											 (0.90, 0.40, 0.65)])),
	"spike_trap": (build_spike_trap, {}),
	"turret": (build_turret, {}),
}

OBJECT_RECIPES = {
	"tree": (build_tree, dict(height=5.6, blobs=7, trunk_r=0.24)),
	"apple_tree": (build_tree, dict(height=4.2, blobs=6, trunk_r=0.20,
									leaf=(0.30, 0.44, 0.22), fruit=(0.58, 0.15, 0.10))),
	"tree_stump": (build_stump, {}),
	"chopped_log": (build_log, {}),
	"stone_large": (build_rock, dict(scale=1.5, count=4)),
	"stone_small": (build_rock, dict(scale=0.75, count=2)),
	"water_stone_small": (build_rock, dict(scale=0.65, count=2,
										   color=(0.34, 0.40, 0.44), color_dark=(0.26, 0.31, 0.35))),
	"raspberry_bush": (build_bush, {}),
	"fiber_bush": (build_bush, dict(leaf=(0.34, 0.47, 0.23), berries=False, twigs=5, tufts=10,
									fiber=(0.68, 0.62, 0.38), twig=(0.38, 0.28, 0.17))),
	"flower_yellow_small": (build_flower, dict(petal=(0.90, 0.76, 0.22), petals=7)),
	"sunflower": (build_flower, dict(height=1.15, petals=11, petal_r=0.17,
									 petal=(0.92, 0.74, 0.18), heart=(0.32, 0.20, 0.10))),
	"mushroom": (build_mushroom, dict(height=0.20, cap=(0.62, 0.30, 0.18))),
	"poison_mushroom": (build_mushroom, dict(height=0.24, cap=(0.42, 0.22, 0.50),
											spot=(0.55, 0.80, 0.45))),
	"cactus": (build_cactus, dict(height=2.0, radius=0.24, tex_size=128)),
	"palm_tree": (build_palm_tree, dict(height=4.6, tex_size=128)),
	"pine_tree": (build_pine_tree, dict(height=5.4, tiers=6, tex_size=128)),
	"ore_copper": (build_ore_rock, dict(scale=1.35, tex_size=144)),
	"seashell": (build_seashell, dict(scale=1.0, tex_size=96)),
}

PLANT_RECIPES = {
	"blood_vine": (build_crop, dict(height=0.85, fruits=4, fruit_shape="pod",
									stem=(0.30, 0.12, 0.12), leaf=(0.36, 0.14, 0.14),
									fruit=(0.50, 0.08, 0.12), glow=0.6, leaves=4)),
	"crystal_cactus": (build_crop, dict(height=0.70, fruits=5, fruit_shape="spike",
										stem=(0.30, 0.40, 0.36), leaf=(0.34, 0.48, 0.44),
										fruit=(0.45, 0.70, 0.95), glow=1.4, leaves=3)),
	"glow_berry": (build_crop, dict(height=0.62, fruits=6, fruit_shape="berry",
									stem=(0.24, 0.34, 0.20), leaf=(0.28, 0.40, 0.22),
									fruit=(0.40, 0.85, 0.85), glow=1.6, leaves=4)),
	"iron_root": (build_crop, dict(height=0.50, fruits=3, fruit_shape="berry",
								   stem=(0.30, 0.30, 0.24), leaf=(0.34, 0.32, 0.26),
								   fruit=(0.42, 0.40, 0.38), leaves=3)),
	"mutant_tomato": (build_crop, dict(height=0.72, fruits=4, fruit_shape="berry",
									   stem=(0.26, 0.38, 0.20), leaf=(0.30, 0.44, 0.22),
									   fruit=(0.62, 0.16, 0.18), leaves=4)),
	"radiation_flower": (build_crop, dict(height=0.80, fruits=3, fruit_shape="flower",
										  stem=(0.34, 0.42, 0.18), leaf=(0.38, 0.46, 0.20),
										  fruit=(0.82, 0.88, 0.30), glow=1.0, leaves=3)),
	"toxic_mushroom": (build_mushroom, dict(height=0.24, cap=(0.42, 0.22, 0.50),
											spot=(0.55, 0.80, 0.45))),
	"void_grass": (build_crop, dict(height=0.75, fruits=0, fruit_shape="berry",
									stem=(0.20, 0.18, 0.28), leaf=(0.24, 0.22, 0.36),
									leaves=7)),
}


# ---------------------------------------------------------------- 通用原型：物品 / 工具


def _im(key, color, style='wood', size=96, normal=False, rough=0.9, metal=0.0):
	return tex_material(key, color, rough, style, 0.25, size, normal, metal)


def _wood_mats(key):
	return (_im(key + "_handle", (0.42, 0.29, 0.17), "wood", 128),
			_im(key + "_grip", (0.28, 0.19, 0.12), "leather", 96))


def item_axe(cfg, key):
	m_handle, m_grip = _wood_mats(key)
	m_head = _im(key + "_head", cfg["head"], cfg.get("style", "stone"), 128, True, 0.55,
				 cfg.get("metal", 0.0))
	m_edge = _im(key + "_edge", cfg.get("edge", cfg["head"]), "stone", 96, False, 0.35,
				 cfg.get("metal", 0.0))
	root = empty("ModelRoot", (0, 0, 0))
	h = cfg.get("len", 0.82)
	handle = cylinder("axe_handle", 0.030, 0.024, h, (0, 0, h * 0.5), m_handle, segments=16,
					  smooth=True)
	parent_to(handle, root)
	grip = cylinder("axe_grip", 0.033, 0.031, 0.14, (0, 0, 0.16), m_grip, segments=14, smooth=True)
	parent_to(grip, root)
	z = h - 0.095
	back = block_x("axe_back", -0.020, 0.010, 0.032, 0.066, 0.034, 0.070, (0, 0, z), m_head, bevel=0.006)
	parent_to(back, root)
	cheek = block_x("axe_cheek", 0.010, 0.150, 0.032, 0.072, 0.026, 0.092, (0, 0, z), m_head, bevel=0.006)
	parent_to(cheek, root)
	blade = block_x("axe_blade", 0.150, 0.215, 0.026, 0.092, 0.013, 0.110, (0, 0, z), m_head, bevel=0.005)
	parent_to(blade, root)
	edge = block_x("axe_edge", 0.215, 0.226, 0.013, 0.110, 0.003, 0.104, (0, 0, z), m_edge, bevel=0.0015)
	parent_to(edge, root)
	for i, zz in enumerate((z - 0.040, z + 0.040)):
		bind = torus("axe_bind_%d" % i, 0.040, 0.006, (0, 0, zz), m_grip, major_seg=14, minor_seg=6)
		parent_to(bind, root)
	return root


def item_pickaxe(cfg, key):
	m_handle, m_grip = _wood_mats(key)
	m_head = _im(key + "_head", cfg["head"], cfg.get("style", "stone"), 128, True, 0.5,
				 cfg.get("metal", 0.0))
	root = empty("ModelRoot", (0, 0, 0))
	h = cfg.get("len", 0.84)
	handle = cylinder("pick_handle", 0.028, 0.022, h, (0, 0, h * 0.5), m_handle, segments=14,
					  smooth=True)
	parent_to(handle, root)
	grip = cylinder("pick_grip", 0.031, 0.029, 0.12, (0, 0, 0.14), m_grip, segments=12, smooth=True)
	parent_to(grip, root)
	z = h - 0.06
	eye = box("pick_eye", (0.075, 0.05, 0.06), (0, 0, z), m_head, bevel=0.006)
	parent_to(eye, root)
	for sx in (-1.0, 1.0):
		pts = [(sx * 0.035, 0, z + 0.005), (sx * 0.110, 0, z + 0.012),
			   (sx * 0.165, 0, z - 0.025), (sx * 0.198, 0, z - 0.095)]
		rads = [0.028, 0.023, 0.014, 0.002]
		for i in range(3):
			seg = limb("pick_spike_%d_%d" % (int(sx), i), pts[i], pts[i + 1],
					   rads[i], rads[i + 1], m_head, segments=8)
			parent_to(seg, root)
	return root


def item_sword(cfg, key):
	m_handle, m_grip = _wood_mats(key)
	m_blade = _im(key + "_blade", cfg["blade"], cfg.get("blade_style", "stone"), 128, True,
				  cfg.get("blade_rough", 0.35), cfg.get("metal", 0.7))
	m_guard = _im(key + "_guard", cfg.get("guard", (0.30, 0.31, 0.33)),
				  cfg.get("guard_style", "stone"), 96, False,
				  cfg.get("guard_rough", 0.5), cfg.get("metal", 0.6))
	root = empty("ModelRoot", (0, 0, 0))
	handle = cylinder("sword_handle", 0.022, 0.020, 0.17, (0, 0, 0.085), m_grip, segments=12,
					  smooth=True)
	parent_to(handle, root)
	pommel = ellipsoid("sword_pommel", 1.0, (0, 0, 0.032), m_guard, scale=(0.035, 0.035, 0.030),
					   segments=12, rings=8)
	parent_to(pommel, root)
	guard = box("sword_guard", (0.20, 0.045, 0.035), (0, 0, 0.185), m_guard, bevel=0.008,
				bevel_segments=2)
	parent_to(guard, root)
	blade = box("sword_blade", (0.070, 0.022, 0.58), (0, 0, 0.50), m_blade,
				taper=(0.42, 0.55), bevel=0.006, bevel_segments=2)
	parent_to(blade, root)
	tip = ellipsoid("sword_tip", 1.0, (0, 0, 0.80), m_blade, scale=(0.014, 0.010, 0.045),
					segments=10, rings=8)
	parent_to(tip, root)
	ridge = box("sword_ridge", (0.012, 0.026, 0.52), (0, 0, 0.50), m_guard, bevel=0.003)
	parent_to(ridge, root)
	return root


def item_spear(cfg, key):
	"""长枪：木杆 + 削尖枪头 + 皮绳缠绕（握点在杆身中后段）。"""
	m_shaft = _im(key + "_shaft", cfg.get("shaft", (0.47, 0.33, 0.19)), "wood", 128)
	m_grip = _im(key + "_grip", (0.28, 0.19, 0.12), "leather", 96)
	m_head = _im(key + "_head", cfg.get("head", (0.44, 0.30, 0.16)), "wood", 96, False, 0.65)
	root = empty("ModelRoot", (0, 0, 0))
	length = float(cfg.get("len", 1.75))
	grip_z = float(cfg.get("grip_z", 0.55))
	shaft = cylinder("spear_shaft", 0.021, 0.017, length, (0, 0, length * 0.5), m_shaft,
					 segments=14, smooth=True)
	parent_to(shaft, root)
	grip = cylinder("spear_grip", 0.025, 0.023, 0.22, (0, 0, grip_z), m_grip,
					segments=12, smooth=True)
	parent_to(grip, root)
	z0 = length
	socket = cylinder("spear_socket", 0.024, 0.019, 0.05, (0, 0, z0 + 0.025), m_grip,
					  segments=12)
	parent_to(socket, root)
	blade = ellipsoid("spear_head", 1.0, (0, 0, z0 + 0.165), m_head,
					  scale=(0.055, 0.020, 0.165), segments=14, rings=10)
	parent_to(blade, root)
	tip = ellipsoid("spear_tip", 1.0, (0, 0, z0 + 0.320), m_head,
					scale=(0.018, 0.012, 0.070), segments=10, rings=8)
	parent_to(tip, root)
	ridge = box("spear_ridge", (0.016, 0.036, 0.26), (0, 0, z0 + 0.16), m_head, bevel=0.003)
	parent_to(ridge, root)
	for i, zz in enumerate((z0 + 0.030, z0 + 0.075, grip_z - 0.12, grip_z + 0.12)):
		bind = torus("spear_bind_%d" % i, 0.028, 0.006, (0, 0, zz), m_grip,
					 major_seg=12, minor_seg=6)
		parent_to(bind, root)
	return root


def item_bow(cfg, key):
	m_wood = _im(key + "_wood", cfg.get("wood", (0.42, 0.29, 0.17)), "wood", 128)
	m_grip = _im(key + "_grip", (0.28, 0.19, 0.12), "leather", 96)
	m_string = _im(key + "_string", (0.78, 0.74, 0.62), "plain", 64, False, 0.7)
	root = empty("ModelRoot", (0, 0, 0))
	pts = [(0, -0.02, 0.007), (0, -0.115, 0.217), (0, -0.13, 0.417),
		   (0, -0.13, 0.497), (0, -0.115, 0.697), (0, -0.02, 0.887)]
	for i in range(len(pts) - 1):
		seg = limb("bow_limb_%d" % i, pts[i], pts[i + 1], 0.017, 0.017, m_wood, segments=10)
		parent_to(seg, root)
	grip = cylinder("bow_grip", 0.024, 0.022, 0.15, (0, -0.135, 0.457), m_grip, segments=12,
					smooth=True)
	parent_to(grip, root)
	string = capsule_between("bow_string", (0, -0.02, 0.012), (0, -0.02, 0.882), 0.004,
							 m_string, segments=6, rings=4)
	parent_to(string, root)
	if cfg.get("toxic"):
		for i in range(4):
			orb = ellipsoid("bow_orb_%d" % i, 1.0,
							(0, -0.14, 0.32 + i * 0.09),
							_emit(key + "_glow", cfg.get("glow", (0.45, 0.85, 0.25)), 1.2),
							scale=(0.018, 0.018, 0.018), segments=10, rings=8)
			parent_to(orb, root)
	return root


def item_arrow(cfg, key):
	m_shaft = _im(key + "_shaft", (0.46, 0.33, 0.19), "wood", 96)
	m_head = _im(key + "_head", cfg.get("head", (0.42, 0.43, 0.45)), "stone", 96, False, 0.4,
				  cfg.get("metal", 0.5))
	m_feather = _im(key + "_feather", cfg.get("feather", (0.82, 0.78, 0.68)), "plain", 64, False)
	root = empty("ModelRoot", (0, 0, 0))
	shaft = cylinder("arrow_shaft", 0.008, 0.008, 0.56, (0, 0, 0.29), m_shaft, segments=8,
					 smooth=True)
	parent_to(shaft, root)
	head = cylinder("arrow_head", 0.0, 0.022, 0.09, (0, 0, 0.595), m_head, segments=8)
	parent_to(head, root)
	head2 = cylinder("arrow_head2", 0.022, 0.0, -0.02, (0, 0, 0.575), m_head, segments=8)
	parent_to(head2, root)
	for i in range(3):
		a = math.tau * i / 3.0
		fin = box("arrow_fin_%d" % i, (0.004, 0.075, 0.10), (0, 0, 0.10), m_feather,
				  rot=(0, 0, a), bevel=0.001)
		fin.location = (math.cos(a) * 0.012, math.sin(a) * 0.012, 0.10)
		parent_to(fin, root)
	if cfg.get("toxic"):
		glow = ellipsoid("arrow_glow", 1.0, (0, 0, 0.60),
						 _emit(key + "_glow", cfg.get("glow", (0.45, 0.85, 0.25)), 1.4),
						 scale=(0.025, 0.025, 0.025), segments=10, rings=8)
		parent_to(glow, root)
	return root


def item_shield(cfg, key):
	m_body = _im(key + "_body", cfg.get("body", (0.45, 0.31, 0.18)), cfg.get("style", "wood"), 128, True)
	m_rim = _im(key + "_rim", cfg.get("rim", (0.30, 0.31, 0.33)), "stone", 96, False, 0.45,
				cfg.get("metal", 0.4))
	root = empty("ModelRoot", (0, 0, 0))
	body = ellipsoid("shield_body", 1.0, (0, 0, 0.38), m_body, scale=(0.30, 0.055, 0.38),
					 segments=20, rings=12)
	parent_to(body, root)
	boss = ellipsoid("shield_boss", 1.0, (0, 0.06, 0.38), m_rim, scale=(0.075, 0.045, 0.075),
					 segments=16, rings=10)
	parent_to(boss, root)
	for sx in (-1.0, 1.0):
		band = box("shield_band_%d" % int(sx), (0.045, 0.075, 0.62), (sx * 0.17, 0.01, 0.38),
				   m_rim, bevel=0.008)
		parent_to(band, root)
	return root


def item_ingot(cfg, key):
	m = _im(key + "_metal", cfg.get("color", (0.52, 0.54, 0.57)), "stone", 128, True, 0.35,
			cfg.get("metal", 0.85))
	root = empty("ModelRoot", (0, 0, 0))
	body = box("ingot_body", (0.30, 0.15, 0.10), (0, 0, 0.05), m, taper=(0.86, 0.80),
			   bevel=0.008, bevel_segments=2)
	parent_to(body, root)
	return root


def item_ore(cfg, key):
	m_rock = _im(key + "_rock", cfg.get("rock", (0.36, 0.36, 0.37)), "stone", 128, True)
	m_ore = _im(key + "_ore", cfg.get("ore", (0.55, 0.35, 0.22)), "stone", 96, False, 0.5,
				cfg.get("metal", 0.2))
	root = empty("ModelRoot", (0, 0, 0))
	rnd = random.Random(_hash_seed(key))
	for i in range(3):
		rr = 0.10 + rnd.random() * 0.06
		ob = ellipsoid("ore_rock_%d" % i, 1.0,
					   ((rnd.random() - 0.5) * 0.16, (rnd.random() - 0.5) * 0.16, rr * 0.8),
					   m_rock, scale=(rr, rr * (0.8 + rnd.random() * 0.4), rr * 0.75),
					   rot=(rnd.random() * 0.3, rnd.random() * 0.3, rnd.random() * 3.0),
					   segments=10, rings=7, smooth=False)
		parent_to(ob, root)
	veins = max(int(cfg.get("veins", 4)), 1)
	for i in range(veins):
		a = math.tau * i / veins + 0.4
		rr2 = 0.028 + 0.012 * (i % 2)
		sh = ellipsoid("ore_vein_%d" % i, 1.0,
					   (math.cos(a) * 0.085, math.sin(a) * 0.085, 0.19 - 0.03 * (i % 2)),
					   m_ore, scale=(rr2, rr2, rr2 * 0.85),
					   rot=(0.4 * i, 0.3 * i, a), segments=8, rings=6, smooth=False)
		parent_to(sh, root)
	return root


def item_wood(cfg, key):
	m_bark = _im(key + "_bark", (0.36, 0.26, 0.16), "wood", 128)
	m_end = _im(key + "_end", (0.58, 0.46, 0.31), "wood", 96, False)
	root = empty("ModelRoot", (0, 0, 0))
	for i, (y, z) in enumerate(((-0.06, 0.09), (0.06, 0.09), (0, 0.25))):
		log = cylinder("wood_log_%d" % i, 0.085, 0.08, 0.62, (0, y, z), m_bark,
					   rot=(0, math.pi * 0.5, 0), segments=14, smooth=True)
		parent_to(log, root)
		for sx in (-1.0, 1.0):
			end = cylinder("wood_end_%d_%d" % (i, int(sx)), 0.082, 0.082, 0.02,
						   (sx * 0.312, y, z), m_end, rot=(0, math.pi * 0.5, 0), segments=14)
			parent_to(end, root)
	return root


def item_fiber(cfg, key):
	"""植物纤维：一束弯曲草茎 + 中段捆绳。"""
	m_strand = _im(key + "_strand", cfg.get("color", (0.68, 0.62, 0.38)), "fur", 96)
	m_cord = _im(key + "_cord", (0.40, 0.30, 0.18), "leather", 96)
	root = empty("ModelRoot", (0, 0, 0))
	rnd = random.Random(_hash_seed(key))
	for i in range(9):
		a = math.tau * i / 9.0
		ox, oy = math.cos(a) * 0.016, math.sin(a) * 0.016
		h = 0.34 + rnd.random() * 0.12
		mid = (ox * 2.4, oy * 2.4, h * 0.62)
		tip = (ox * 5.0 + (rnd.random() - 0.5) * 0.05,
			   oy * 5.0 + (rnd.random() - 0.5) * 0.05, h)
		parent_to(limb("fiber_stem_a_%d" % i, (ox, oy, 0.0), mid, 0.008, 0.006,
					   m_strand, segments=6), root)
		parent_to(limb("fiber_stem_b_%d" % i, mid, tip, 0.006, 0.0015,
					   m_strand, segments=6), root)
	tie = torus("fiber_tie", 0.032, 0.009, (0, 0, 0.15), m_cord, major_seg=12, minor_seg=6)
	parent_to(tie, root)
	return root


def item_torch(cfg, key):
	m_wood = _im(key + "_wood", (0.40, 0.28, 0.16), "wood", 96)
	m_wrap = _im(key + "_wrap", (0.30, 0.21, 0.12), "leather", 96)
	m_flame = _emit(key + "_flame", (1.0, 0.55, 0.16), 3.2)
	root = empty("ModelRoot", (0, 0, 0))
	stick = cylinder("torch_stick", 0.026, 0.020, 0.52, (0, 0, 0.26), m_wood, segments=12,
					 smooth=True)
	parent_to(stick, root)
	wrap = cylinder("torch_wrap", 0.040, 0.034, 0.12, (0, 0, 0.55), m_wrap, segments=12,
					smooth=True)
	parent_to(wrap, root)
	flame = ellipsoid("torch_flame", 1.0, (0, 0, 0.65), m_flame, scale=(0.045, 0.045, 0.085),
					  segments=12, rings=10)
	parent_to(flame, root)
	return root


def item_produce(cfg, key):
	shape = cfg.get("shape", "sphere")
	m_body = _im(key + "_body", cfg["color"], cfg.get("style", "skin"), 96, False, 0.9)
	m_leaf = _im(key + "_leaf", cfg.get("leaf", (0.30, 0.46, 0.20)), "fur", 96)
	root = empty("ModelRoot", (0, 0, 0))
	if shape == "sphere":
		body = ellipsoid("produce_body", 1.0, (0, 0, cfg.get("r", 0.13)), m_body,
						 scale=(cfg.get("r", 0.13), cfg.get("r", 0.13) * 0.95,
								cfg.get("rz", 0.12)), segments=20, rings=14)
		parent_to(body, root)
	elif shape == "cone":
		h = cfg.get("h", 0.22)
		body = cylinder("produce_body", 0.0, cfg.get("r", 0.055), h, (0, 0, h * 0.5), m_body,
						segments=14, smooth=True)
		parent_to(body, root)
		for i in range(3):
			a = math.tau * i / 3.0
			tip = capsule_between("produce_leaf_%d" % i, (0, 0, h * 0.95),
								  (math.cos(a) * 0.035, math.sin(a) * 0.035, h + 0.13),
								  0.012, m_leaf, segments=6, rings=4)
			parent_to(tip, root)
	elif shape == "cob":
		body = ellipsoid("produce_body", 1.0, (0, 0, 0.12), m_body,
						 scale=(0.055, 0.055, 0.17), segments=16, rings=12)
		parent_to(body, root)
		for i in range(2):
			a = math.pi * i
			husk = ellipsoid("produce_husk_%d" % i, 1.0,
							 (math.cos(a) * 0.045, math.sin(a) * 0.045, 0.10), m_leaf,
							 scale=(0.030, 0.075, 0.15), rot=(0, 0, a), segments=12, rings=8)
			parent_to(husk, root)
	elif shape == "lumpy":
		r = cfg.get("r", 0.11)
		for i, (x, y) in enumerate(((0, 0), (0.045, 0.02), (-0.04, -0.02))):
			body = ellipsoid("produce_body_%d" % i, 1.0, (x, y, r * (0.85 + i * 0.04)), m_body,
							 scale=(r, r * 0.85, r * 0.75), rot=(0, 0, i * 0.7),
							 segments=16, rings=10)
			parent_to(body, root)
	elif shape == "pod":
		r = cfg.get("r", 0.05)
		body = ellipsoid("produce_body", 1.0, (0, 0, 0.10), m_body,
						 scale=(r, r * 0.7, 0.15), rot=(0.15, 0, 0.3), segments=14, rings=10)
		parent_to(body, root)
		thorn = capsule_between("produce_thorn", (0, 0, 0.24), (0, 0, 0.29), 0.010, m_body,
								segments=6, rings=4)
		parent_to(thorn, root)
	if cfg.get("outer_leaves"):
		r = cfg.get("r", 0.13)
		for i in range(5):
			a = math.tau * i / 5.0 + 0.35
			leaf = ellipsoid("produce_outer_leaf_%d" % i, 1.0,
							 (math.cos(a) * r * 0.58, math.sin(a) * r * 0.58, r * 0.62),
							 m_leaf, scale=(r * 0.66, r * 0.34, r * 0.36),
							 rot=(0.0, 0.4, a), segments=12, rings=8)
			parent_to(leaf, root)
	if cfg.get("top_leaves"):
		for i in range(4):
			a = math.tau * i / 4.0
			leaf = ellipsoid("produce_top_leaf_%d" % i, 1.0,
							 (math.cos(a) * 0.06, math.sin(a) * 0.06, cfg.get("r", 0.13) * 1.85),
							 m_leaf, scale=(0.06, 0.025, 0.012), rot=(0, 0, a),
							 segments=10, rings=6)
			parent_to(leaf, root)
	if cfg.get("stem"):
		st = cylinder("produce_stem", 0.012, 0.010, cfg.get("r", 0.13) * 0.9,
					  (0, 0, cfg.get("r", 0.13) * 1.55), m_leaf, segments=8)
		parent_to(st, root)
	return root


def item_seed(cfg, key):
	m_bag = _im(key + "_bag", cfg.get("bag", (0.60, 0.52, 0.36)), "cloth", 96)
	m_seed = _im(key + "_seed", cfg.get("seed", (0.52, 0.40, 0.22)), "skin", 64, False)
	m_tie = _im(key + "_tie", (0.34, 0.26, 0.16), "plain", 64, False)
	root = empty("ModelRoot", (0, 0, 0))
	body = ellipsoid("seed_bag", 1.0, (0, 0, 0.085), m_bag, scale=(0.095, 0.09, 0.085),
					 segments=16, rings=12)
	parent_to(body, root)
	neck = cylinder("seed_neck", 0.030, 0.040, 0.07, (0, 0, 0.19), m_bag, segments=12, smooth=True)
	parent_to(neck, root)
	tie = torus("seed_tie", 0.033, 0.008, (0, 0, 0.205), m_tie, major_seg=12, minor_seg=5)
	parent_to(tie, root)
	for i in range(4):
		a = math.tau * i / 4.0
		s = ellipsoid("seed_item_%d" % i, 1.0,
					  (math.cos(a) * 0.045, math.sin(a) * 0.045, 0.245), m_seed,
					  scale=(0.016, 0.010, 0.010), rot=(0, 0, a), segments=8, rings=6)
		parent_to(s, root)
	return root


def item_fish(cfg, key):
	m_body = _im(key + "_body", cfg["color"], "skin", 128, True, 0.55)
	m_dark = _im(key + "_dark", cfg.get("color_dark", cfg["color"]), "skin", 96, False)
	m_fin = _im(key + "_fin", cfg.get("fin", cfg["color"]), "plain", 64, False)
	root = empty("ModelRoot", (0, 0, 0))
	body = ellipsoid("fish_body", 1.0, (0, 0, 0.13), m_body, scale=(0.10, 0.27, 0.13),
					 segments=20, rings=14)
	parent_to(body, root)
	head = ellipsoid("fish_head", 1.0, (0, 0.19, 0.13), m_body, scale=(0.078, 0.09, 0.105),
					 segments=16, rings=10)
	parent_to(head, root)
	tail_stalk = capsule_between("fish_tail_stalk", (0, -0.24, 0.13), (0, -0.30, 0.13),
								 0.030, m_body, segments=8, rings=6)
	parent_to(tail_stalk, root)
	for sx in (-1.0, 1.0):
		eye = ellipsoid("fish_eye_%d" % int(sx), 1.0, (sx * 0.060, 0.22, 0.155),
						make_material(key + "_eye", (0.04, 0.04, 0.05), 0.3),
						scale=(0.017, 0.017, 0.017), segments=8, rings=6)
		parent_to(eye, root)
	tail = new_mesh_object("fish_tail", [(-0.02, 0, 0), (0.02, 0, 0), (0, -0.16, 0.10),
										 (0, -0.16, -0.10)], [(0, 1, 2), (1, 3, 2), (0, 2, 3), (1, 0, 3)],
						   m_fin, loc=(0, -0.30, 0.13), bevel=0.003, smooth=True)
	parent_to(tail, root)
	dorsal = new_mesh_object("fish_dorsal",
							 [(-0.006, -0.07, 0), (-0.006, 0.09, 0), (-0.006, 0.02, 0.10),
							  (0.006, -0.07, 0), (0.006, 0.09, 0), (0.006, 0.02, 0.10)],
							 [(0, 2, 1), (3, 4, 5), (0, 1, 4, 3), (1, 2, 5, 4), (2, 0, 3, 5)],
							 m_fin, loc=(0, 0.10, 0.238), bevel=0.002, smooth=False)
	parent_to(dorsal, root)
	return root


def item_bottle(cfg, key):
	m_glass = _im(key + "_glass", cfg.get("glass", (0.42, 0.52, 0.50)), "plain", 96, False, 0.25)
	m_liquid = _emit(key + "_liquid", cfg["liquid"], cfg.get("glow", 0.6))
	m_cork = _im(key + "_cork", (0.44, 0.33, 0.18), "wood", 64, False)
	root = empty("ModelRoot", (0, 0, 0))
	body = cylinder("bottle_body", 0.070, 0.075, 0.16, (0, 0, 0.08), m_glass, segments=16,
					smooth=True)
	parent_to(body, root)
	liquid = cylinder("bottle_liquid", 0.062, 0.066, 0.11, (0, 0, 0.06), m_liquid, segments=14,
					  smooth=True)
	parent_to(liquid, root)
	shoulder = cylinder("bottle_shoulder", 0.075, 0.030, 0.06, (0, 0, 0.19), m_glass, segments=16,
						smooth=True)
	parent_to(shoulder, root)
	neck = cylinder("bottle_neck", 0.028, 0.026, 0.07, (0, 0, 0.245), m_glass, segments=12,
					smooth=True)
	parent_to(neck, root)
	cork = cylinder("bottle_cork", 0.026, 0.024, 0.035, (0, 0, 0.29), m_cork, segments=10)
	parent_to(cork, root)
	return root


def item_bowl(cfg, key):
	m_bowl = _im(key + "_bowl", cfg.get("bowl", (0.52, 0.46, 0.38)), "stone", 96, False, 0.7)
	m_food = _im(key + "_food", cfg.get("food", (0.60, 0.38, 0.18)), "skin", 96, False)
	root = empty("ModelRoot", (0, 0, 0))
	bowl = cylinder("bowl_body", 0.085, 0.155, 0.09, (0, 0, 0.045), m_bowl, segments=18,
					smooth=True)
	parent_to(bowl, root)
	rim = torus("bowl_rim", 0.150, 0.012, (0, 0, 0.092), m_bowl, major_seg=18, minor_seg=5)
	parent_to(rim, root)
	soup = cylinder("bowl_soup", 0.140, 0.140, 0.012, (0, 0, 0.083), m_food, segments=18)
	parent_to(soup, root)
	rnd = random.Random(_hash_seed(key))
	for i in range(4):
		a = math.tau * i / 4.0
		bit = ellipsoid("bowl_bit_%d" % i, 1.0,
						(math.cos(a) * 0.07, math.sin(a) * 0.07, 0.095),
						_im(key + "_bit_%d" % i, cfg.get("bit", (0.72, 0.52, 0.24)), "skin", 64, False),
						scale=(0.022, 0.018, 0.012), segments=8, rings=6)
		parent_to(bit, root)
	if cfg.get("steam") is not None:
		for i in range(2):
			s = ellipsoid("bowl_steam_%d" % i, 1.0, ((i - 0.5) * 0.05, 0, 0.16 + i * 0.04),
						  _im(key + "_steam_%d" % i, (0.86, 0.86, 0.82), "plain", 32, False, 0.9),
						  scale=(0.03, 0.03, 0.05), segments=8, rings=6)
			parent_to(s, root)
	return root


def item_bread(cfg, key):
	m_crust = _im(key + "_crust", cfg.get("crust", (0.60, 0.38, 0.18)), "skin", 96, False, 0.85)
	m_crumb = _im(key + "_crumb", (0.44, 0.27, 0.13), "skin", 64, False)
	root = empty("ModelRoot", (0, 0, 0))
	body = ellipsoid("bread_body", 1.0, (0, 0, 0.075), m_crust, scale=(0.17, 0.095, 0.085),
					 segments=20, rings=12)
	parent_to(body, root)
	for i in range(3):
		cut = box("bread_cut_%d" % i, (0.010, 0.095, 0.008), (-0.06 + i * 0.06, 0, 0.146),
				  m_crumb, rot=(0, 0.5, 0), bevel=0.002)
		parent_to(cut, root)
	return root


def item_meat(cfg, key):
	m_meat = _im(key + "_meat", cfg["color"], "skin", 96, False, 0.7)
	m_bone = _im(key + "_bone", (0.80, 0.76, 0.64), "bone", 64, False)
	fat_c = cfg.get("fat", (0.82, 0.72, 0.58))
	m_fat = _im(key + "_fat", fat_c, "skin", 64, False)
	root = empty("ModelRoot", (0, 0, 0))
	body = ellipsoid("meat_body", 1.0, (0, 0, 0.075), m_meat, scale=(0.13, 0.10, 0.075),
					 segments=18, rings=12)
	parent_to(body, root)
	for i in range(2):
		strip = ellipsoid("meat_fat_%d" % i, 1.0, (0.02 - i * 0.05, 0, 0.14 - i * 0.02), m_fat,
						  scale=(0.06, 0.05, 0.012), segments=10, rings=6)
		parent_to(strip, root)
	bone = capsule_between("meat_bone", (-0.04, -0.02, 0.06), (-0.16, -0.05, 0.02), 0.020,
						   m_bone, segments=8, rings=6)
	parent_to(bone, root)
	knob = ellipsoid("meat_knob", 1.0, (-0.165, -0.052, 0.02), m_bone,
					 scale=(0.028, 0.028, 0.028), segments=10, rings=8)
	parent_to(knob, root)
	if cfg.get("rot"):
		for i in range(4):
			a = math.tau * i / 4.0
			sp = ellipsoid("meat_spot_%d" % i, 1.0,
						   (math.cos(a) * 0.07, math.sin(a) * 0.05, 0.11 + (i % 2) * 0.02),
						   _im(key + "_spot", (0.34, 0.40, 0.18), "skin", 64, False),
						   scale=(0.018, 0.014, 0.010), segments=8, rings=6)
			parent_to(sp, root)
	return root


def item_egg(cfg, key):
	m = _im(key + "_shell", cfg.get("color", (0.88, 0.84, 0.74)), "bone", 96, False, 0.6)
	root = empty("ModelRoot", (0, 0, 0))
	body = ellipsoid("egg_body", 1.0, (0, 0, cfg.get("h", 0.065)), m,
					 scale=(0.052, 0.052, cfg.get("h", 0.065) * 1.15), segments=18, rings=12)
	parent_to(body, root)
	if cfg.get("spots"):
		for i in range(4):
			a = math.tau * i / 4.0
			sp = ellipsoid("egg_spot_%d" % i, 1.0,
						   (math.cos(a) * 0.035, math.sin(a) * 0.035, 0.075 + (i % 2) * 0.02),
						   _im(key + "_spot", (0.42, 0.50, 0.26), "skin", 64, False),
						   scale=(0.014, 0.014, 0.009), segments=8, rings=6)
			parent_to(sp, root)
	return root


def item_fried_egg(cfg, key):
	m_pan = _im(key + "_pan", (0.24, 0.24, 0.26), "stone", 96, False, 0.4, 0.6)
	m_white = _im(key + "_white", (0.92, 0.90, 0.82), "skin", 64, False, 0.7)
	m_yolk = _im(key + "_yolk", (0.92, 0.66, 0.16), "skin", 64, False, 0.5)
	root = empty("ModelRoot", (0, 0, 0))
	pan = cylinder("pan_body", 0.15, 0.16, 0.03, (0, 0, 0.015), m_pan, segments=20, smooth=True)
	parent_to(pan, root)
	handle = capsule_between("pan_handle", (0.15, 0, 0.02), (0.34, 0, 0.035), 0.018, m_pan,
							 segments=8, rings=6)
	parent_to(handle, root)
	white = ellipsoid("egg_white", 1.0, (0, 0, 0.045), m_white, scale=(0.10, 0.085, 0.018),
					  segments=16, rings=10)
	parent_to(white, root)
	yolk = ellipsoid("egg_yolk", 1.0, (0.01, 0.01, 0.055), m_yolk, scale=(0.036, 0.036, 0.024),
					 segments=14, rings=10)
	parent_to(yolk, root)
	return root


def item_sack(cfg, key):
	m_sack = _im(key + "_sack", cfg.get("bag", (0.60, 0.54, 0.42)), "cloth", 96)
	m_tie = _im(key + "_tie", (0.34, 0.26, 0.16), "plain", 64, False)
	m_tag = _im(key + "_tag", cfg.get("tag", (0.72, 0.62, 0.40)), "cloth", 64, False)
	root = empty("ModelRoot", (0, 0, 0))
	body = ellipsoid("sack_body", 1.0, (0, 0, 0.14), m_sack, scale=(0.13, 0.12, 0.15),
					 segments=16, rings=12)
	parent_to(body, root)
	neck = cylinder("sack_neck", 0.045, 0.060, 0.07, (0, 0, 0.29), m_sack, segments=12, smooth=True)
	parent_to(neck, root)
	tie = torus("sack_tie", 0.050, 0.009, (0, 0, 0.30), m_tie, major_seg=12, minor_seg=5)
	parent_to(tie, root)
	tag = box("sack_tag", (0.05, 0.012, 0.07), (0.08, 0.10, 0.14), m_tag, rot=(0, 0, 0.3),
			  bevel=0.003)
	parent_to(tag, root)
	return root


def item_hide(cfg, key):
	m = _im(key + "_hide", cfg["color"], cfg.get("style", "leather"), 96, True, 0.85)
	root = empty("ModelRoot", (0, 0, 0))
	count = int(cfg.get("layers", 3))
	for i in range(count):
		layer = box("hide_layer_%d" % i, (0.24 - i * 0.02, 0.17 - i * 0.01, 0.028),
					(0.008 * i, -0.006 * i, 0.014 + i * 0.028), m,
					rot=(0, 0, 0.10 * (i - 1)), bevel=0.010, bevel_segments=2)
		parent_to(layer, root)
	if cfg.get("fluff"):
		for i in range(6):
			a = math.tau * i / 6.0
			p = ellipsoid("hide_fluff_%d" % i, 1.0,
						  (math.cos(a) * 0.09, math.sin(a) * 0.09, 0.06 + (i % 3) * 0.03),
						  m, scale=(0.045, 0.045, 0.035), segments=10, rings=8)
			parent_to(p, root)
	return root


def item_bone(cfg, key):
	m = _im(key + "_bone", (0.80, 0.76, 0.64), "bone", 96, True, 0.8)
	root = empty("ModelRoot", (0, 0, 0))
	shaft = cylinder("bone_shaft", 0.020, 0.020, 0.26, (0, 0, 0.15), m, segments=10, smooth=True)
	parent_to(shaft, root)
	for sz in (0.02, 0.28):
		for sx in (-1.0, 1.0):
			knob = ellipsoid("bone_knob_%d_%d" % (int(sz * 100), int(sx)), 1.0,
							 (sx * 0.022, 0, sz), m, scale=(0.028, 0.028, 0.030),
							 segments=10, rings=8)
			parent_to(knob, root)
	return root


def item_gel(cfg, key):
	m = _emit(key + "_gel", cfg["color"], cfg.get("glow", 0.8))
	root = empty("ModelRoot", (0, 0, 0))
	body = ellipsoid("gel_body", 1.0, (0, 0, 0.06), m, scale=(0.11, 0.10, 0.06),
					 segments=18, rings=12)
	parent_to(body, root)
	for i in range(3):
		a = math.tau * i / 3.0 + 0.4
		drop = ellipsoid("gel_drop_%d" % i, 1.0,
						 (math.cos(a) * 0.09, math.sin(a) * 0.09, 0.03), m,
						 scale=(0.025, 0.025, 0.022), segments=10, rings=8)
		parent_to(drop, root)
	return root


def item_pill(cfg, key):
	m_body = _im(key + "_body", cfg.get("body", (0.82, 0.80, 0.76)), "cloth", 96)
	m_cap = _im(key + "_cap", cfg.get("cap", (0.35, 0.55, 0.45)), "plain", 64, False)
	m_pill = _im(key + "_pill", cfg.get("pill", (0.92, 0.90, 0.86)), "plain", 64, False)
	root = empty("ModelRoot", (0, 0, 0))
	body = cylinder("pill_bottle", 0.060, 0.060, 0.13, (0, 0, 0.065), m_body, segments=14,
					smooth=True)
	parent_to(body, root)
	cap = cylinder("pill_cap", 0.062, 0.058, 0.035, (0, 0, 0.148), m_cap, segments=14, smooth=True)
	parent_to(cap, root)
	for i in range(2):
		p = capsule_between("pill_%d" % i, (0.09 + i * 0.05, 0.02, 0.012),
							(0.12 + i * 0.05, 0.05, 0.012), 0.014, m_pill, segments=8, rings=5)
		parent_to(p, root)
	return root


def item_ammo(cfg, key):
	m_box = _im(key + "_box", (0.30, 0.32, 0.22), "cloth", 96)
	m_metal = _im(key + "_metal", (0.62, 0.52, 0.28), "stone", 64, False, 0.35, 0.8)
	root = empty("ModelRoot", (0, 0, 0))
	if cfg.get("kind") == "rounds":
		for i in range(5):
			round_ = cylinder("ammo_round_%d" % i, 0.012, 0.012, 0.10,
							  (-0.08 + i * 0.04, 0.0, 0.05), m_metal, segments=8)
			parent_to(round_, root)
		return root
	body = box("ammo_box", (0.24, 0.15, 0.09), (0, 0, 0.045), m_box, bevel=0.008)
	parent_to(body, root)
	lid = box("ammo_lid", (0.25, 0.16, 0.025), (0, 0, 0.10), m_box, bevel=0.006)
	parent_to(lid, root)
	for i in range(5):
		round_ = cylinder("ammo_round_%d" % i, 0.011, 0.011, 0.09,
						  (-0.08 + i * 0.04, 0.0, 0.14), m_metal, segments=8)
		parent_to(round_, root)
	return root


def item_gun(cfg, key):
	kind = cfg.get("kind", "pistol")
	m_metal = _im(key + "_metal", (0.22, 0.23, 0.25), "stone", 128, True, 0.35, 0.8)
	m_grip = _im(key + "_grip", (0.26, 0.18, 0.12), "leather", 96)
	m_wood = _im(key + "_wood", (0.36, 0.25, 0.15), "wood", 96)
	root = empty("ModelRoot", (0, 0, 0))
	if kind == "pistol":
		body = box("gun_body", (0.05, 0.16, 0.07), (0, 0.02, 0.137), m_metal, bevel=0.006)
		parent_to(body, root)
		barrel = cylinder("gun_barrel", 0.016, 0.014, 0.18, (0, 0.10, 0.152), m_metal,
						  rot=(math.pi * 0.5, 0, 0), segments=10)
		parent_to(barrel, root)
		grip = box("gun_grip", (0.045, 0.06, 0.13), (0, -0.045, 0.072), m_grip,
				   rot=(-0.35, 0, 0), bevel=0.008)
		parent_to(grip, root)
	elif kind == "rifle":
		body = box("gun_body", (0.06, 0.55, 0.08), (0, 0.05, 0.14), m_metal, bevel=0.006)
		parent_to(body, root)
		barrel = cylinder("gun_barrel", 0.015, 0.012, 0.34, (0, 0.36, 0.15), m_metal,
						  rot=(math.pi * 0.5, 0, 0), segments=10)
		parent_to(barrel, root)
		stock = box("gun_stock", (0.06, 0.18, 0.07), (0, -0.22, 0.12), m_wood, bevel=0.012)
		parent_to(stock, root)
		scope = cylinder("gun_scope", 0.022, 0.022, 0.14, (0, 0.06, 0.21), m_metal,
						 rot=(math.pi * 0.5, 0, 0), segments=10)
		parent_to(scope, root)
		grip = box("gun_grip", (0.04, 0.05, 0.10), (0, -0.10, 0.06), m_grip,
				   rot=(-0.3, 0, 0), bevel=0.006)
		parent_to(grip, root)
	elif kind == "shotgun":
		body = box("gun_body", (0.07, 0.46, 0.075), (0, 0.05, 0.14), m_metal, bevel=0.006)
		parent_to(body, root)
		for i in range(2):
			barrel = cylinder("gun_barrel_%d" % i, 0.017, 0.015, 0.34,
							  (0.022 - i * 0.044, 0.34, 0.155), m_metal,
							  rot=(math.pi * 0.5, 0, 0), segments=10)
			parent_to(barrel, root)
		stock = box("gun_stock", (0.06, 0.18, 0.07), (0, -0.20, 0.12), m_wood, bevel=0.012)
		parent_to(stock, root)
		grip = box("gun_grip", (0.04, 0.05, 0.09), (0, -0.07, 0.06), m_grip,
				   rot=(-0.3, 0, 0), bevel=0.006)
		parent_to(grip, root)
	else:
		body = box("gun_body", (0.055, 0.30, 0.09), (0, 0.03, 0.14), m_metal, bevel=0.006)
		parent_to(body, root)
		barrel = cylinder("gun_barrel", 0.013, 0.012, 0.16, (0, 0.22, 0.15), m_metal,
						  rot=(math.pi * 0.5, 0, 0), segments=10)
		parent_to(barrel, root)
		mag = box("gun_mag", (0.035, 0.04, 0.12), (0, 0.02, 0.065), m_metal, bevel=0.005)
		parent_to(mag, root)
		grip = box("gun_grip", (0.04, 0.05, 0.09), (0, -0.10, 0.07), m_grip,
				   rot=(-0.3, 0, 0), bevel=0.006)
		parent_to(grip, root)
	return root


def item_melee(cfg, key):
	kind = cfg.get("kind", "bat")
	m_metal = _im(key + "_metal", (0.40, 0.42, 0.44), "stone", 128, True, 0.35, 0.75)
	m_wood = _im(key + "_wood", (0.40, 0.28, 0.16), "wood", 96)
	m_grip = _im(key + "_grip", (0.24, 0.17, 0.11), "leather", 96)
	root = empty("ModelRoot", (0, 0, 0))
	if kind == "bat":
		body = cylinder("bat_body", 0.030, 0.055, 0.62, (0, 0, 0.33), m_wood, segments=14,
						smooth=True)
		parent_to(body, root)
		cap = ellipsoid("bat_cap", 1.0, (0, 0, 0.635), m_wood, scale=(0.055, 0.055, 0.028),
						segments=14, rings=8)
		parent_to(cap, root)
		grip = cylinder("bat_grip", 0.034, 0.031, 0.14, (0, 0, 0.07), m_grip, segments=12,
						smooth=True)
		parent_to(grip, root)
	elif kind == "machete":
		handle = box("machete_handle", (0.045, 0.05, 0.15), (0, 0, 0.075), m_grip, bevel=0.006)
		parent_to(handle, root)
		blade = box("machete_blade", (0.07, 0.018, 0.46), (0.01, 0, 0.38), m_metal,
					rot=(0, 0.06, 0), taper=(0.55, 0.7), bevel=0.004)
		parent_to(blade, root)
	else:
		body = box("saw_body", (0.10, 0.35, 0.16), (0, 0.08, 0.08), m_metal, bevel=0.015)
		parent_to(body, root)
		bar = box("saw_bar", (0.035, 0.46, 0.10), (0, 0.48, 0.07), m_metal, bevel=0.006)
		parent_to(bar, root)
		sprocket = cylinder("saw_sprocket", 0.048, 0.048, 0.02, (0.056, 0.27, 0.07), m_metal,
							rot=(0, math.pi * 0.5, 0), segments=14)
		parent_to(sprocket, root)
		for si, sz in enumerate((0.018, 0.122)):
			for i in range(8):
				tooth = box("saw_tooth_%d_%d" % (si, i), (0.045, 0.024, 0.028),
							(0, 0.30 + i * 0.05, sz), m_metal,
							rot=(0, 0, 0.4 if i % 2 == 0 else -0.4), bevel=0.002)
				parent_to(tooth, root)
		rear = torus("saw_handle_rear", 0.062, 0.012, (0, -0.10, 0.17), m_grip,
					 rot=(0, math.pi * 0.5, 0), major_seg=14, minor_seg=6)
		parent_to(rear, root)
		front = torus("saw_handle_front", 0.070, 0.011, (0, 0.02, 0.155), m_grip,
					  rot=(math.pi * 0.5, 0, 0), major_seg=14, minor_seg=6)
		parent_to(front, root)
	return root


def item_hoe(cfg, key):
	m_handle = _im(key + "_handle", (0.42, 0.29, 0.17), "wood", 96)
	m_blade = _im(key + "_blade", cfg.get("blade", (0.42, 0.43, 0.45)), "stone", 96, False, 0.55,
				  cfg.get("metal", 0.2))
	root = empty("ModelRoot", (0, 0, 0))
	h = cfg.get("len", 0.78)
	handle = cylinder("hoe_handle", 0.026, 0.021, h, (0, 0, h * 0.5), m_handle, segments=12,
					  smooth=True)
	parent_to(handle, root)
	neck = capsule_between("hoe_neck", (0, 0, h * 0.94), (0, 0.10, h * 0.92), 0.020, m_blade,
						   segments=8, rings=6)
	parent_to(neck, root)
	blade = box("hoe_blade", (0.055, 0.14, 0.025), (0, 0.16, h * 0.90), m_blade, bevel=0.004)
	parent_to(blade, root)
	return root


def item_sickle(cfg, key):
	m_handle = _im(key + "_handle", (0.38, 0.27, 0.16), "wood", 96)
	m_blade = _im(key + "_blade", (0.55, 0.56, 0.58), "stone", 96, False, 0.4, 0.6)
	root = empty("ModelRoot", (0, 0, 0))
	handle = cylinder("sickle_handle", 0.024, 0.020, 0.24, (0, 0, 0.12), m_handle, segments=10,
					  smooth=True)
	parent_to(handle, root)
	pts = [(0, 0, 0.24), (0.10, 0, 0.30), (0.19, 0, 0.42), (0.20, 0, 0.56)]
	rads = [0.022, 0.018, 0.010, 0.002]
	for i in range(len(pts) - 1):
		seg = limb("sickle_blade_%d" % i, pts[i], pts[i + 1], rads[i], rads[i + 1],
				   m_blade, segments=8)
		seg.scale = (0.40, 1.0, 1.0)
		parent_to(seg, root)
	return root


def item_rod(cfg, key):
	m_rod = _im(key + "_rod", (0.40, 0.30, 0.18), "wood", 128)
	m_metal = _im(key + "_metal", (0.45, 0.46, 0.48), "stone", 96, False, 0.4, 0.6)
	m_string = _im(key + "_string", (0.82, 0.80, 0.72), "plain", 32, False)
	root = empty("ModelRoot", (0, 0, 0))
	rod = cylinder("rod_body", 0.020, 0.007, 1.15, (0, 0, 0.58), m_rod, segments=10, smooth=True)
	parent_to(rod, root)
	reel = cylinder("rod_reel", 0.048, 0.048, 0.022, (0.036, 0, 0.24), m_metal,
					rot=(0, math.pi * 0.5, 0), segments=14)
	parent_to(reel, root)
	crank = box("rod_crank", (0.016, 0.014, 0.075), (0.052, 0, 0.24), m_metal, bevel=0.003)
	parent_to(crank, root)
	grip = cylinder("rod_grip", 0.026, 0.024, 0.20, (0, 0, 0.14), _im(key + "_grip", (0.26, 0.18, 0.12), "leather", 64),
					segments=10, smooth=True)
	parent_to(grip, root)
	line = capsule_between("rod_line", (0, 0, 1.14), (0, 0.16, 0.12), 0.003, m_string, segments=4, rings=3)
	parent_to(line, root)
	hook = capsule_between("rod_hook", (0, 0.16, 0.12), (0, 0.20, 0.085), 0.005, m_metal, segments=4, rings=3)
	parent_to(hook, root)
	return root


def item_bucket(cfg, key):
	m = _im(key + "_metal", cfg.get("color", (0.42, 0.44, 0.46)), "stone", 96, False, 0.5, 0.5)
	root = empty("ModelRoot", (0, 0, 0))
	body = cylinder("bucket_body", 0.13, 0.16, 0.26, (0, 0, 0.13), m, segments=16, smooth=True)
	parent_to(body, root)
	rim = torus("bucket_rim", 0.16, 0.012, (0, 0, 0.26), m, major_seg=16, minor_seg=5)
	parent_to(rim, root)
	handle = torus("bucket_handle", 0.15, 0.010, (0, 0, 0.30), m, rot=(math.pi * 0.5, 0, 0),
				   major_seg=16, minor_seg=4)
	parent_to(handle, root)
	return root


def item_can(cfg, key):
	m = _im(key + "_metal", (0.42, 0.50, 0.46), "stone", 96, False, 0.5, 0.4)
	root = empty("ModelRoot", (0, 0, 0))
	body = cylinder("can_body", 0.11, 0.10, 0.20, (0, 0, 0.10), m, segments=16, smooth=True)
	parent_to(body, root)
	spout = capsule_between("can_spout", (0.08, 0.04, 0.13), (0.26, 0.10, 0.26), 0.020, m,
							segments=8, rings=6)
	parent_to(spout, root)
	head = cylinder("can_head", 0.030, 0.045, 0.03, (0.27, 0.10, 0.275), m, segments=10)
	parent_to(head, root)
	handle = torus("can_handle", 0.08, 0.010, (0, 0, 0.24), m, rot=(math.pi * 0.5, 0, 0),
				   major_seg=14, minor_seg=4)
	parent_to(handle, root)
	return root


def item_crystal(cfg, key):
	m = _emit(key + "_crystal", cfg["color"], cfg.get("glow", 1.4))
	root = empty("ModelRoot", (0, 0, 0))
	for i in range(5):
		a = math.tau * i / 5.0
		h = 0.24 + (i % 3) * 0.10
		c = capsule_between("crystal_%d" % i, (math.cos(a) * 0.05, math.sin(a) * 0.05, 0.0),
							(math.cos(a) * 0.10, math.sin(a) * 0.10, h), 0.035, m,
							segments=6, rings=4)
		parent_to(c, root)
	return root


def item_petal(cfg, key):
	m = _emit(key + "_petal", cfg["color"], cfg.get("glow", 0.8))
	m_heart = _im(key + "_heart", (0.42, 0.44, 0.24), "skin", 64, False)
	root = empty("ModelRoot", (0, 0, 0))
	for i in range(6):
		a = math.tau * i / 6.0
		p = ellipsoid("petal_%d" % i, 1.0,
					  (math.cos(a) * 0.055, math.sin(a) * 0.055, 0.05), m,
					  scale=(0.040, 0.020, 0.008), rot=(0.25, 0, a), segments=10, rings=6)
		parent_to(p, root)
	heart = ellipsoid("petal_heart", 1.0, (0, 0, 0.045), m_heart, scale=(0.032, 0.032, 0.022),
					  segments=12, rings=8)
	parent_to(heart, root)
	return root


def item_core(cfg, key):
	"""异能核心：元素色晶体 + 内核发光 + 环绕碎片（tier 0..5 逐级增大）。"""
	tier = int(cfg.get("tier", 0))
	color = cfg["color"]
	m_shell = _im(key + "_shell", tuple(c * 0.72 for c in color), "stone", 96, True, 0.5, 0.05)
	m_core = _emit(key + "_core", color, 2.6)
	scale = 0.075 + tier * 0.012
	root = empty("ModelRoot", (0, 0, 0))
	core = ellipsoid("core_inner", 1.0, (0, 0, scale * 1.45), m_core,
					 scale=(scale * 0.80, scale * 0.80, scale * 0.92), segments=14, rings=10)
	parent_to(core, root)
	shards = 4 + tier // 2
	for i in range(shards):
		a = math.tau * i / shards + tier * 0.4
		rb = scale * (0.55 + 0.08 * (i % 2))
		rt = scale * (0.95 + 0.10 * (i % 3))
		z1 = scale * (2.60 + 0.22 * (i % 2))
		s = limb("core_shard_%d" % i,
				 (math.cos(a) * rb, math.sin(a) * rb, 0.0),
				 (math.cos(a) * rt, math.sin(a) * rt, z1),
				 scale * (0.32 + 0.04 * (i % 2)), 0.0015, m_shell, segments=7)
		parent_to(s, root)
	return root


def item_zombie_core(cfg, key):
	m_flesh = _im(key + "_flesh", (0.42, 0.16, 0.14), "skin", 96, False, 0.5)
	m_glow = _emit(key + "_glow", (0.62, 0.95, 0.30), 2.0)
	root = empty("ModelRoot", (0, 0, 0))
	body = ellipsoid("zcore_body", 1.0, (0, 0, 0.09), m_flesh, scale=(0.10, 0.10, 0.09),
					 segments=18, rings=12)
	parent_to(body, root)
	for i in range(3):
		ring = torus("zcore_vein_%d" % i, 0.094, 0.009, (0, 0, 0.09), m_glow,
					 rot=(0.6 + i * 0.5, 0.4 * i, 0.9 * i), major_seg=20, minor_seg=5)
		parent_to(ring, root)
	return root


def item_artifact(cfg, key):
	kind = cfg.get("kind", "shard")
	m_dark = _im(key + "_dark", (0.30, 0.30, 0.34), "stone", 96, True, 0.4, 0.3)
	m_glow = _emit(key + "_glow", cfg.get("glow", (0.55, 0.45, 0.95)), 1.8)
	m_wood = _im(key + "_wood", (0.42, 0.30, 0.18), "wood", 64, False)
	root = empty("ModelRoot", (0, 0, 0))
	if kind == "shard":
		for i in range(3):
			a = math.tau * i / 3.0
			sh = capsule_between("artifact_shard_%d" % i, (0, 0, 0.0),
								 (math.cos(a) * 0.06, math.sin(a) * 0.06, 0.20 + i * 0.04),
								 0.030, m_dark, segments=6, rings=4)
			parent_to(sh, root)
		glow = ellipsoid("artifact_glow", 1.0, (0, 0, 0.13), m_glow,
						 scale=(0.045, 0.045, 0.045), segments=10, rings=8)
		parent_to(glow, root)
	elif kind == "flask":
		body = ellipsoid("artifact_flask", 1.0, (0, 0, 0.10), _im(key + "_glass", (0.40, 0.50, 0.50), "plain", 64, False, 0.2),
						 scale=(0.09, 0.09, 0.10), segments=16, rings=10)
		parent_to(body, root)
		liq = ellipsoid("artifact_liquid", 1.0, (0, 0, 0.08), m_glow,
						scale=(0.07, 0.07, 0.07), segments=14, rings=10)
		parent_to(liq, root)
		neck = cylinder("artifact_neck", 0.030, 0.026, 0.07, (0, 0, 0.21),
						_im(key + "_glass2", (0.40, 0.50, 0.50), "plain", 64, False, 0.2),
						segments=10)
		parent_to(neck, root)
		cork = cylinder("artifact_cork", 0.026, 0.024, 0.03, (0, 0, 0.245), m_wood, segments=10)
		parent_to(cork, root)
	elif kind == "orb":
		orb = ellipsoid("artifact_orb", 1.0, (0, 0, 0.12), m_glow,
						scale=(0.09, 0.09, 0.09), segments=16, rings=10)
		parent_to(orb, root)
		for i in range(2):
			ring = torus("artifact_ring_%d" % i, 0.12 + i * 0.02, 0.008, (0, 0, 0.12), m_dark,
						 rot=(math.pi * 0.5 * i, 0.4 * i, 0), major_seg=18, minor_seg=4)
			parent_to(ring, root)
	elif kind == "shell":
		for i in range(4):
			ring = torus("artifact_shell_%d" % i, 0.105 - i * 0.024, 0.028 - i * 0.004,
						 (0.012 * i, 0.01 * i, 0.035 + i * 0.045), m_dark,
						 rot=(math.pi * 0.42, 0, 0.4 * i), major_seg=16, minor_seg=6)
			parent_to(ring, root)
	elif kind == "scroll":
		body = cylinder("artifact_scroll", 0.06, 0.06, 0.26, (0, 0, 0.06), m_wood,
						rot=(0, math.pi * 0.5, 0), segments=12, smooth=True)
		parent_to(body, root)
		for sx in (-1.0, 1.0):
			cap = cylinder("artifact_cap_%d" % int(sx), 0.065, 0.065, 0.02, (sx * 0.14, 0, 0.06),
						   m_dark, rot=(0, math.pi * 0.5, 0), segments=12)
			parent_to(cap, root)
		ribbon = box("artifact_ribbon", (0.04, 0.12, 0.012), (0, 0, 0.13), m_glow, bevel=0.003)
		parent_to(ribbon, root)
	else:  # vial
		body = cylinder("artifact_vial", 0.035, 0.040, 0.14, (0, 0, 0.07),
						_im(key + "_glass3", (0.40, 0.50, 0.50), "plain", 64, False, 0.2),
						segments=12, smooth=True)
		parent_to(body, root)
		liq = cylinder("artifact_vial_liq", 0.030, 0.034, 0.10, (0, 0, 0.06), m_glow,
					   segments=10, smooth=True)
		parent_to(liq, root)
		cap = cylinder("artifact_vial_cap", 0.032, 0.030, 0.03, (0, 0, 0.155), m_wood, segments=10)
		parent_to(cap, root)
	return root


def item_armor(cfg, key):
	m = _im(key + "_armor", cfg.get("color", (0.38, 0.36, 0.30)), cfg.get("style", "leather"), 128, True)
	m_rim = _im(key + "_rim", (0.28, 0.26, 0.22), "bone", 96, False)
	root = empty("ModelRoot", (0, 0, 0))
	chest = ellipsoid("armor_chest", 1.0, (0, 0, 0.22), m, scale=(0.20, 0.11, 0.22),
					  segments=18, rings=12)
	parent_to(chest, root)
	collar = torus("armor_collar", 0.072, 0.014, (0, 0, 0.415), m_rim, major_seg=16, minor_seg=6)
	parent_to(collar, root)
	belt = torus("armor_belt", 0.175, 0.016, (0, 0, 0.075), m_rim, major_seg=18, minor_seg=6)
	parent_to(belt, root)
	for sx in (-1.0, 1.0):
		pad = ellipsoid("armor_pad_%d" % int(sx), 1.0, (sx * 0.185, 0, 0.355), m,
						scale=(0.080, 0.078, 0.052), segments=14, rings=10)
		parent_to(pad, root)
		strap = box("armor_strap_%d" % int(sx), (0.035, 0.014, 0.22), (sx * 0.075, 0.108, 0.23),
					m_rim, bevel=0.004)
		parent_to(strap, root)
	return root


def item_rice_ball(cfg, key):
	m_rice = _im(key + "_rice", (0.90, 0.88, 0.82), "skin", 64, False)
	m_nori = _im(key + "_nori", (0.12, 0.16, 0.12), "plain", 64, False)
	root = empty("ModelRoot", (0, 0, 0))
	body = ellipsoid("rice_ball", 1.0, (0, 0, 0.075), m_rice, scale=(0.10, 0.09, 0.085),
					 segments=16, rings=12)
	parent_to(body, root)
	nori = box("rice_nori", (0.09, 0.11, 0.10), (0, 0.005, 0.06), m_nori, bevel=0.004)
	parent_to(nori, root)
	return root


def item_wheat(cfg, key):
	m_stem = _im(key + "_stem", (0.62, 0.52, 0.26), "fur", 64, False)
	m_head = _im(key + "_head", (0.78, 0.66, 0.34), "fur", 64, False)
	root = empty("ModelRoot", (0, 0, 0))
	for i in range(6):
		a = math.tau * i / 6.0
		ox, oy = math.cos(a) * 0.035, math.sin(a) * 0.035
		st = capsule_between("wheat_stem_%d" % i, (ox, oy, 0.0), (ox * 1.6, oy * 1.6, 0.34),
							 0.008, m_stem, segments=6, rings=4)
		parent_to(st, root)
		head = ellipsoid("wheat_head_%d" % i, 1.0, (ox * 1.6, oy * 1.6, 0.38), m_head,
						 scale=(0.018, 0.018, 0.045), rot=(0.2 * math.cos(a), 0.2 * math.sin(a), 0),
						 segments=8, rings=6)
		parent_to(head, root)
	return root


# ---------------------------------------------------------------- 物品配方（工具/食物/材料/异能核心）

ITEM_RECIPES = {}


def _reg(stem, func, cfg=None):
	ITEM_RECIPES[stem] = (func, cfg or {})


STONE_HEAD = ((0.44, 0.45, 0.47), 0.0)
IRON_HEAD = ((0.52, 0.54, 0.57), 0.80)
ADAM_HEAD = ((0.36, 0.60, 0.56), 0.70)

for _mat, (_hc, _hm) in (("iron", IRON_HEAD), ("adamantite", ADAM_HEAD)):
	_reg("axe_" + _mat, item_axe, dict(head=_hc, metal=_hm,
									   edge=tuple(min(1.0, c * 1.25) for c in _hc)))
	_reg("pickaxe_" + _mat, item_pickaxe, dict(head=_hc, metal=_hm))
	_reg("sword_" + _mat, item_sword, dict(blade=_hc, metal=_hm,
										   guard=(0.34, 0.34, 0.36) if _mat == "iron" else (0.30, 0.44, 0.42)))
	_reg("bow_" + _mat, item_bow, dict(wood=(0.42, 0.29, 0.17) if _mat == "iron" else (0.32, 0.40, 0.34)))

_reg("pickaxe_stone", item_pickaxe, dict(head=STONE_HEAD[0], metal=0.0))
_reg("sword_stone", item_sword, dict(blade=STONE_HEAD[0], metal=0.0, guard=(0.36, 0.30, 0.22)))
_reg("axe_wood", item_axe, dict(head=(0.56, 0.41, 0.23), metal=0.0, style="wood",
								edge=(0.66, 0.51, 0.29)))
_reg("sword_wood", item_sword, dict(blade=(0.57, 0.42, 0.24), metal=0.0,
									guard=(0.44, 0.32, 0.19), blade_style="wood",
									guard_style="wood", blade_rough=0.72, guard_rough=0.72))
_reg("spear_wood", item_spear, dict())
_reg("sword_adamantite", item_sword, dict(blade=ADAM_HEAD[0], metal=0.7,
										  guard=(0.30, 0.44, 0.42)))
_reg("crystal_sword", item_sword, dict(blade=(0.58, 0.82, 0.95), metal=0.15,
									   guard=(0.40, 0.55, 0.60)))
_reg("bow_wood", item_bow, dict())
_reg("toxic_bow", item_bow, dict(wood=(0.32, 0.38, 0.24), toxic=True,
								 glow=(0.45, 0.85, 0.25)))
_reg("arrow", item_arrow, dict())
_reg("bone_arrow", item_arrow, dict(head=(0.78, 0.74, 0.62), metal=0.0))
_reg("toxic_arrow", item_arrow, dict(head=(0.55, 0.80, 0.30), metal=0.0, toxic=True,
									 glow=(0.45, 0.85, 0.25)))
_reg("weapon_shield_wood", item_shield, dict())
_reg("weapon_shield_iron", item_shield, dict(body=(0.42, 0.44, 0.47), style="stone",
											 rim=(0.55, 0.56, 0.58), metal=0.6))
_reg("iron_ingot", item_ingot, dict())
_reg("coal", item_ore, dict(rock=(0.20, 0.20, 0.21), ore=(0.10, 0.10, 0.11), veins=2))
_reg("iron_ore", item_ore, dict(rock=(0.36, 0.36, 0.37), ore=(0.62, 0.40, 0.24), veins=5,
								metal=0.3))
_reg("adamantine_ore", item_ore, dict(rock=(0.30, 0.32, 0.35), ore=(0.35, 0.65, 0.60),
									  veins=5, metal=0.4))
_reg("stone", item_ore, dict(rock=(0.42, 0.42, 0.43), ore=(0.50, 0.50, 0.50), veins=2))
_reg("wood", item_wood, dict())
_reg("fiber", item_fiber, dict())
_reg("torch", item_torch, dict())

_reg("gun_pistol", item_gun, dict(kind="pistol"))
_reg("gun_rifle", item_gun, dict(kind="rifle"))
_reg("gun_shotgun", item_gun, dict(kind="shotgun"))
_reg("gun_smg", item_gun, dict(kind="smg"))
_reg("melee_bat", item_melee, dict(kind="bat"))
_reg("melee_machete", item_melee, dict(kind="machete"))
_reg("melee_chainsaw", item_melee, dict(kind="chainsaw"))
_reg("hoe_wood", item_hoe, dict(blade=(0.46, 0.36, 0.22), metal=0.0))
_reg("hoe_iron", item_hoe, dict(blade=(0.52, 0.54, 0.57), metal=0.7))
_reg("sickle", item_sickle, dict())
_reg("fishing_rod", item_rod, dict())
_reg("bucket", item_bucket, dict())
_reg("watering_can", item_can, dict())
_reg("chitin_armor", item_armor, dict(color=(0.42, 0.34, 0.24), style="leather"))

# 作物产物 / 食材
_reg("cabbage", item_produce, dict(shape="sphere", color=(0.46, 0.62, 0.28), r=0.13,
								   rz=0.115, top_leaves=True, outer_leaves=True))
_reg("carrot", item_produce, dict(shape="cone", color=(0.82, 0.42, 0.18), h=0.22, r=0.055))
_reg("corn", item_produce, dict(shape="cob", color=(0.88, 0.72, 0.28)))
_reg("potato", item_produce, dict(shape="lumpy", color=(0.68, 0.54, 0.34), r=0.11))
_reg("baked_potato", item_produce, dict(shape="lumpy", color=(0.55, 0.38, 0.20), r=0.11))
_reg("pumpkin", item_produce, dict(shape="sphere", color=(0.86, 0.46, 0.14), r=0.17,
								   rz=0.14, stem=True))
_reg("tomato", item_produce, dict(shape="sphere", color=(0.80, 0.20, 0.16), r=0.11,
								  top_leaves=True))
_reg("mutant_tomato", item_produce, dict(shape="sphere", color=(0.66, 0.18, 0.30), r=0.12,
										 top_leaves=True))
_reg("blood_vine_fruit", item_produce, dict(shape="pod", color=(0.55, 0.08, 0.12), r=0.06))
_reg("iron_root", item_produce, dict(shape="lumpy", color=(0.42, 0.40, 0.36), r=0.10))
_reg("crystal_spike", item_crystal, dict(color=(0.55, 0.80, 0.95), glow=0.7))
_reg("radiation_petal", item_petal, dict(color=(0.75, 0.90, 0.30), glow=0.6))
_reg("toxic_gel", item_gel, dict(color=(0.35, 0.75, 0.25), glow=0.8))
_reg("venom_gland", item_gel, dict(color=(0.50, 0.62, 0.18), glow=0.35))
_reg("shell", item_artifact, dict(kind="shell"))

_reg("seed", item_seed, dict())
_SEED_COLORS = {
	"carrot_seed": (0.82, 0.46, 0.20), "corn_seed": (0.86, 0.72, 0.30),
	"potato_seed": (0.60, 0.48, 0.30), "pumpkin_seed": (0.84, 0.52, 0.20),
	"tomato_seed": (0.76, 0.24, 0.20), "cabbage_seed": (0.44, 0.60, 0.28),
	"wheat_seed": (0.82, 0.68, 0.32), "rice_seed": (0.84, 0.80, 0.66),
	"blood_vine_seed": (0.50, 0.12, 0.16), "crystal_cactus_seed": (0.40, 0.64, 0.62),
	"glow_berry_seed": (0.38, 0.72, 0.72), "iron_root_seed": (0.42, 0.40, 0.36),
	"mutant_tomato_seed": (0.58, 0.20, 0.40), "radiation_flower_seed": (0.66, 0.76, 0.28),
	"void_grass_seed": (0.30, 0.24, 0.40),
}
for _stem, _sc in _SEED_COLORS.items():
	_reg(_stem, item_seed, dict(seed=_sc, bag=tuple(min(1.0, c * 0.85 + 0.20) for c in _sc)))

_reg("egg", item_egg, dict())
_reg("mutant_egg", item_egg, dict(color=(0.72, 0.80, 0.62), h=0.075, spots=True))
_reg("fried_egg", item_fried_egg, dict())
_reg("glow_omelette", item_fried_egg, dict())
_reg("bread", item_bread, dict())
_reg("corn_bread", item_bread, dict(crust=(0.74, 0.58, 0.28)))
_reg("rice_ball", item_rice_ball, dict())
_reg("wheat", item_wheat, dict())

_FISH = {
	"fish_bass": ((0.46, 0.52, 0.36), (0.34, 0.40, 0.26)),
	"fish_carp": ((0.58, 0.46, 0.30), (0.44, 0.34, 0.22)),
	"fish_catfish": ((0.34, 0.32, 0.28), (0.24, 0.23, 0.20)),
	"fish_golden": ((0.86, 0.68, 0.22), (0.68, 0.50, 0.12)),
	"fish_salmon": ((0.80, 0.42, 0.30), (0.64, 0.30, 0.22)),
}
for _stem, (_c, _d) in _FISH.items():
	_reg(_stem, item_fish, dict(color=_c, color_dark=_d))

_MEAT = {
	"raw_beef": ((0.62, 0.20, 0.18), False), "raw_pork": ((0.78, 0.46, 0.42), False),
	"raw_mutton": ((0.64, 0.30, 0.26), False), "raw_chicken": ((0.80, 0.60, 0.48), False),
	"raw_rabbit": ((0.68, 0.46, 0.40), False), "roasted_meat": ((0.50, 0.30, 0.16), False),
	"rotten_flesh": ((0.42, 0.44, 0.22), True), "mutant_beef": ((0.50, 0.32, 0.42), True),
	"mutant_chicken_meat": ((0.56, 0.44, 0.30), True),
	"mutant_rabbit_meat": ((0.48, 0.34, 0.30), True),
}
for _stem, (_c, _r) in _MEAT.items():
	_reg(_stem, item_meat, dict(color=_c, rot=_r))

_SOUP = {
	"carrot_soup": ((0.86, 0.50, 0.20), (0.86, 0.62, 0.30)),
	"pumpkin_soup": ((0.88, 0.52, 0.16), (0.90, 0.68, 0.28)),
	"tomato_soup": ((0.74, 0.20, 0.16), (0.82, 0.34, 0.24)),
	"fish_soup": ((0.62, 0.55, 0.40), (0.76, 0.70, 0.52)),
	"meat_stew": ((0.44, 0.26, 0.14), (0.58, 0.38, 0.20)),
	"apocalypse_stew": ((0.38, 0.36, 0.22), (0.52, 0.56, 0.28)),
	"blood_soup": ((0.52, 0.08, 0.10), (0.66, 0.16, 0.18)),
	"vegetable_salad": ((0.40, 0.58, 0.24), (0.54, 0.72, 0.30)),
	"mutant_feast": ((0.46, 0.30, 0.22), (0.62, 0.42, 0.26)),
}
for _stem, (_c, _b) in _SOUP.items():
	_reg(_stem, item_bowl, dict(food=_c, bit=_b))

_BOTTLE = {
	"milk": ((0.90, 0.90, 0.86), 0.1), "mutant_milk": ((0.72, 0.80, 0.62), 0.2),
	"purified_water": ((0.30, 0.55, 0.70), 0.25), "serum": ((0.80, 0.16, 0.12), 0.9),
	"full_cure": ((0.85, 0.30, 0.55), 0.9), "energy_potion": ((0.25, 0.75, 0.95), 1.2),
	"greater_energy_potion": ((0.35, 0.55, 0.98), 1.5),
	"night_vision_potion": ((0.45, 0.80, 0.35), 1.0),
	"radiation_tea": ((0.70, 0.85, 0.25), 0.7),
}
for _stem, (_c, _g) in _BOTTLE.items():
	_reg(_stem, item_bottle, dict(liquid=_c, glow=_g))

_reg("anti_radiation_pill", item_pill, dict(cap=(0.45, 0.62, 0.35)))
_reg("anti_infection_pill", item_pill, dict(cap=(0.62, 0.40, 0.30)))
_reg("zombie_core", item_zombie_core, dict())
_reg("core_fragment", item_artifact, dict(kind="shard", glow=(0.55, 0.75, 0.95)))
_reg("awakening_booster", item_artifact, dict(kind="flask", glow=(0.70, 0.45, 0.95)))
_reg("affinity_reset", item_artifact, dict(kind="orb", glow=(0.45, 0.65, 0.95)))
_reg("skill_reroll", item_artifact, dict(kind="scroll", glow=(0.85, 0.72, 0.30)))
_reg("zombie_essence", item_artifact, dict(kind="vial", glow=(0.55, 0.90, 0.35)))
_reg("toxic_mushroom_spore", item_artifact, dict(kind="vial", glow=(0.62, 0.42, 0.85)))

_reg("bullet", item_ammo, dict(kind="rounds"))
_reg("rifle_ammo", item_ammo, dict())
_reg("gunpowder", item_sack, dict(bag=(0.32, 0.32, 0.34), tag=(0.44, 0.44, 0.40)))
_reg("flour", item_sack, dict(bag=(0.82, 0.78, 0.68)))
_reg("bone_meal", item_sack, dict(bag=(0.72, 0.68, 0.56)))
_reg("basic_fertilizer", item_sack, dict(bag=(0.40, 0.34, 0.24)))
_reg("advanced_fertilizer", item_sack, dict(bag=(0.32, 0.44, 0.30)))
_reg("mutant_fertilizer", item_sack, dict(bag=(0.38, 0.34, 0.42)))
_reg("rice_grain", item_sack, dict(bag=(0.85, 0.82, 0.70)))
_reg("rice", item_sack, dict(bag=(0.88, 0.86, 0.76)))
_reg("leather", item_hide, dict(color=(0.36, 0.24, 0.15)))
_reg("rabbit_fur", item_hide, dict(color=(0.58, 0.50, 0.42), fluff=True))
_reg("wool", item_hide, dict(color=(0.82, 0.80, 0.74), layers=2, fluff=True))
_reg("chitin", item_hide, dict(color=(0.42, 0.36, 0.24)))
_reg("void_fiber", item_hide, dict(color=(0.26, 0.22, 0.32), style="fur"))
_reg("bone", item_bone, dict())
_reg("cactus_flesh", item_produce, dict(shape="sphere", color=(0.36, 0.62, 0.30),
									  r=0.11, rz=0.12, style="fur"))
_reg("coconut", item_produce, dict(shape="sphere", color=(0.36, 0.25, 0.15),
								   r=0.15, rz=0.16, style="wood", stem=True))
_reg("pine_resin", item_gel, dict(color=(0.80, 0.52, 0.16), glow=0.18))
_reg("copper_ore", item_ore, dict(rock=(0.36, 0.35, 0.36), ore=(0.76, 0.45, 0.20),
								   veins=5, metal=0.4))

ELEMENT_COLORS = {
	"body": (0.78, 0.42, 0.38), "earth": (0.56, 0.42, 0.24), "fire": (0.95, 0.35, 0.12),
	"healing": (0.45, 0.90, 0.55), "ice": (0.45, 0.78, 0.95), "lightning": (0.95, 0.88, 0.30),
	"plant": (0.35, 0.70, 0.30), "psychic": (0.75, 0.40, 0.85), "shadow": (0.38, 0.26, 0.46),
	"spatial": (0.40, 0.60, 0.85), "universal": (0.85, 0.80, 0.55), "wind": (0.62, 0.88, 0.80),
}
for _elem, _col in ELEMENT_COLORS.items():
	for _tier in range(6):
		_reg("%s_%d" % (_elem, _tier), item_core, dict(color=_col, tier=_tier))


# ---------------------------------------------------------------- 模型：玩家（分件 GLB：捏脸/服装变体）

PLAYER_SHOULDER_X = 0.178
PLAYER_SHOULDER_Y = 1.40
PLAYER_UPPER_LEN = 0.26
PLAYER_FORE_LEN = 0.24
PLAYER_HIP_X = 0.090
PLAYER_LEG_LEN = 0.92
PLAYER_HEAD_Z = 1.66

HEAD_CENTER = (0.0, 0.008, PLAYER_HEAD_Z)
FACE_BASE = (0.083, 0.103, 0.118)

# 4 躯干/全身体型（2 男 2 女，卡通夸张轮廓）：除头以外的身体、手、脚、服装均由该档案统一驱动
TORSO_PROFILES = [
	dict(key="burly", shoulder=1.17, chest=1.16, waist=1.08, hip=1.02, bust=0.0, butt=0.0,
		 arm=1.22, forearm=1.16, thigh=1.16, calf=1.18, neck=1.10,
		 shoulder_scale=1.17, hip_x_scale=1.02),
	dict(key="lean", shoulder=0.94, chest=0.93, waist=0.86, hip=0.92, bust=0.0, butt=0.0,
		 arm=0.86, forearm=0.86, thigh=0.88, calf=0.86, neck=0.95,
		 shoulder_scale=0.94, hip_x_scale=0.95),
	dict(key="curvy", shoulder=0.86, chest=1.00, waist=0.74, hip=1.22, bust=1.00, butt=1.00,
		 arm=0.82, forearm=0.82, thigh=1.14, calf=0.98, neck=0.86,
		 shoulder_scale=0.86, hip_x_scale=1.10),
	dict(key="slim", shoulder=0.83, chest=0.90, waist=0.80, hip=1.08, bust=0.52, butt=0.52,
		 arm=0.78, forearm=0.78, thigh=0.92, calf=0.84, neck=0.82,
		 shoulder_scale=0.83, hip_x_scale=1.03),
]

# 4 脸型（2 男 2 女）：头骨/下颌/颧骨/眉弓/眼窝/下巴在雕刻函数中统一变形，五官按同一变形面贴合
FACE_STYLES = [
	dict(key="hero", jaw_w=1.15, chin_narrow=0.18, face_len=1.02, cheek=0.18, hollow=0.05,
		 brow=1.00, socket=0.55, muzzle=0.30, chin=0.90, chin_drop=0.020,
		 sx=1.02, sy=1.00, sz=1.00),
	dict(key="sharp", jaw_w=0.97, chin_narrow=0.36, face_len=1.06, cheek=0.04, hollow=0.85,
		 brow=0.85, socket=0.72, muzzle=0.16, chin=0.70, chin_drop=0.012,
		 sx=0.94, sy=0.99, sz=1.04),
	dict(key="soft", jaw_w=0.86, chin_narrow=0.28, face_len=0.94, cheek=0.82, hollow=0.00,
		 brow=0.25, socket=0.42, muzzle=0.36, chin=0.35, chin_drop=-0.016,
		 sx=1.03, sy=1.00, sz=0.95),
	dict(key="oval", jaw_w=0.82, chin_narrow=0.46, face_len=1.03, cheek=0.40, hollow=0.10,
		 brow=0.22, socket=0.48, muzzle=0.30, chin=0.42, chin_drop=0.008,
		 sx=0.93, sy=1.00, sz=1.03),
]

EYE_STYLES = [
	# 0-7 偏硬朗/中性：锐利窄眼 / 沉静 / 标准 / 鹰眼 / 细长 / 小眼 / 下垂 / 慵懒
	dict(w=0.185, h=0.068, tilt=9.0, iris=0.64, lash=0.30, flick=True, sparkle=False),
	dict(w=0.165, h=0.086, tilt=0.0, iris=0.62, lash=0.25, flick=False, sparkle=False),
	dict(w=0.172, h=0.126, tilt=-2.0, iris=0.74, lash=0.22, flick=False, sparkle=True),
	dict(w=0.192, h=0.094, tilt=12.0, iris=0.64, lash=0.27, flick=True, sparkle=True),
	dict(w=0.172, h=0.090, tilt=2.0, iris=0.64, lash=0.24, flick=False, sparkle=False),
	dict(w=0.180, h=0.074, tilt=13.0, iris=0.58, lash=0.32, flick=True, sparkle=False),
	dict(w=0.192, h=0.052, tilt=6.0, iris=0.56, lash=0.26, flick=False, sparkle=False),
	dict(w=0.132, h=0.070, tilt=3.0, iris=0.62, lash=0.22, flick=False, sparkle=False),
	dict(w=0.172, h=0.090, tilt=-10.0, iris=0.60, lash=0.22, flick=False, sparkle=False),
	dict(w=0.166, h=0.066, tilt=-3.0, iris=0.58, lash=0.30, flick=False, sparkle=False),
	# 8-15 圆润/灵动：明亮圆眼(当前2) / 上挑猫眼(当前3) / 圆润 / 杏眼 / 月牙 / 明亮 / 温柔 / 甜美
	dict(w=0.158, h=0.112, tilt=0.0, iris=0.68, lash=0.20, flick=False, sparkle=True),
	dict(w=0.180, h=0.086, tilt=5.0, iris=0.66, lash=0.24, flick=False, sparkle=True),
	dict(w=0.168, h=0.060, tilt=4.0, iris=0.55, lash=0.36, flick=False, sparkle=False),
	dict(w=0.182, h=0.100, tilt=2.0, iris=0.72, lash=0.22, flick=False, sparkle=True),
	dict(w=0.165, h=0.096, tilt=-4.0, iris=0.66, lash=0.20, flick=False, sparkle=True),
	dict(w=0.190, h=0.108, tilt=3.0, iris=0.70, lash=0.25, flick=True, sparkle=True),
]

BROW_STYLES = [
	dict(lat0=-0.215, lat1=0.175, base_v=0.205, slope=0.115, arch=0.010, thick=0.060, taper=0.72),
	dict(lat0=-0.200, lat1=0.165, base_v=0.220, slope=0.018, arch=0.008, thick=0.052, taper=0.70),
	dict(lat0=-0.185, lat1=0.165, base_v=0.225, slope=0.005, arch=0.075, thick=0.034, taper=0.42),
	dict(lat0=-0.175, lat1=0.190, base_v=0.240, slope=0.020, arch=0.105, thick=0.026, taper=0.34),
	dict(lat0=-0.205, lat1=0.160, base_v=0.222, slope=0.000, arch=0.004, thick=0.040, taper=0.62),
	dict(lat0=-0.205, lat1=0.170, base_v=0.215, slope=0.020, arch=0.020, thick=0.072, taper=0.80),
	dict(lat0=-0.210, lat1=0.175, base_v=0.205, slope=0.045, arch=0.015, thick=0.082, taper=0.85),
	dict(lat0=-0.220, lat1=0.165, base_v=0.200, slope=0.140, arch=0.004, thick=0.056, taper=0.68),
	dict(lat0=-0.215, lat1=0.160, base_v=0.195, slope=0.170, arch=0.000, thick=0.062, taper=0.74),
	dict(lat0=-0.200, lat1=0.175, base_v=0.225, slope=0.050, arch=0.018, thick=0.064, taper=0.78),
	dict(lat0=-0.180, lat1=0.160, base_v=0.228, slope=-0.008, arch=0.085, thick=0.024, taper=0.30),
	dict(lat0=-0.195, lat1=0.175, base_v=0.235, slope=0.012, arch=0.030, thick=0.020, taper=0.28),
	dict(lat0=-0.170, lat1=0.175, base_v=0.250, slope=0.025, arch=0.140, thick=0.024, taper=0.26),
	dict(lat0=-0.185, lat1=0.165, base_v=0.225, slope=0.010, arch=0.090, thick=0.036, taper=0.45),
	dict(lat0=-0.180, lat1=0.175, base_v=0.238, slope=0.000, arch=0.120, thick=0.028, taper=0.30),
	dict(lat0=-0.195, lat1=0.170, base_v=0.222, slope=0.030, arch=0.050, thick=0.044, taper=0.55),
]

NOSE_STYLES = [
	dict(z_top=0.10, z_bot=-0.35, w_top=0.046, w_tip=0.118, wing=0.030, height=0.0175,
		 peak=0.78, hook=0.00, upturn=0.000, base_off=0.004),
	dict(z_top=0.11, z_bot=-0.37, w_top=0.044, w_tip=0.124, wing=0.026, height=0.0200,
		 peak=0.76, hook=0.34, upturn=-0.010, base_off=0.004),
	dict(z_top=0.09, z_bot=-0.31, w_top=0.040, w_tip=0.104, wing=0.036, height=0.0110,
		 peak=0.83, hook=0.00, upturn=0.012, base_off=0.004),
	dict(z_top=0.10, z_bot=-0.32, w_top=0.036, w_tip=0.088, wing=0.024, height=0.0090,
		 peak=0.80, hook=0.00, upturn=0.010, base_off=0.004),
]

MOUTH_STYLES = [
	dict(half_w=0.255, upper=0.032, lower=0.046, smile=0.004, bow=0.22, pout=0.0024, beard=1),
	dict(half_w=0.310, upper=0.038, lower=0.054, smile=0.028, bow=0.16, pout=0.0026, beard=2),
	dict(half_w=0.255, upper=0.055, lower=0.070, smile=0.016, bow=0.48, pout=0.0036, beard=0),
	dict(half_w=0.175, upper=0.042, lower=0.056, smile=0.008, bow=0.32, pout=0.0038, beard=0),
	dict(half_w=0.235, upper=0.026, lower=0.036, smile=0.000, bow=0.05, pout=0.0010, beard=0),
	dict(half_w=0.270, upper=0.036, lower=0.044, smile=0.026, bow=0.18, pout=0.0024, beard=0),
	dict(half_w=0.150, upper=0.044, lower=0.050, smile=0.002, bow=0.10, pout=0.0042, beard=0),
	dict(half_w=0.230, upper=0.060, lower=0.078, smile=0.006, bow=0.10, pout=0.0034, beard=0),
	dict(half_w=0.330, upper=0.032, lower=0.042, smile=0.008, bow=0.12, pout=0.0020, beard=0),
	dict(half_w=0.240, upper=0.020, lower=0.028, smile=0.004, bow=0.12, pout=0.0012, beard=0),
	dict(half_w=0.235, upper=0.036, lower=0.046, smile=0.030, bow=0.30, pout=0.0028, beard=0),
	dict(half_w=0.235, upper=0.034, lower=0.044, smile=-0.020, bow=0.15, pout=0.0022, beard=0),
	dict(half_w=0.250, upper=0.032, lower=0.046, smile=0.002, bow=0.08, pout=0.0018, beard=3),
	dict(half_w=0.220, upper=0.040, lower=0.052, smile=0.012, bow=0.25, pout=0.0028, beard=0),
	dict(half_w=0.205, upper=0.050, lower=0.058, smile=0.010, bow=0.62, pout=0.0034, beard=0),
	dict(half_w=0.240, upper=0.062, lower=0.074, smile=0.010, bow=0.30, pout=0.0040, beard=0),
]


def _player_materials():
	"""(白基色纯色材质 + Godot 端 albedo 染色) 的材质表；名称用于 Godot 识别槽位。"""
	m = {}
	m["skin"] = make_material("m_skin", (1.0, 1.0, 1.0), 0.56)
	m["hair"] = make_material("m_hair", (1.0, 1.0, 1.0), 0.44)
	m["upper"] = make_material("m_upper", (1.0, 1.0, 1.0), 0.88)
	m["lower"] = make_material("m_lower", (1.0, 1.0, 1.0), 0.88)
	m["shoe"] = make_material("m_shoe", (1.0, 1.0, 1.0), 0.62)
	m["torso"] = make_material("m_torso", (1.0, 1.0, 1.0), 0.58)
	m["legs"] = make_material("m_legs", (1.0, 1.0, 1.0), 0.62)
	m["arm"] = make_material("m_arm", (1.0, 1.0, 1.0), 0.58)
	m["foot"] = make_material("m_foot", (1.0, 1.0, 1.0), 0.62)
	m["trim"] = make_material("m_trim", (1.0, 1.0, 1.0), 0.60)
	m["metal"] = make_material("m_metal", (0.62, 0.64, 0.68), 0.30, metallic=0.86)
	m["sclera"] = make_material("m_sclera", (0.95, 0.95, 0.93), 0.25)
	m["eye"] = make_material("m_eye", (0.50, 0.62, 0.80), 0.18)
	m["pupil"] = make_material("m_pupil", (0.06, 0.05, 0.05), 0.16)
	m["mouth"] = make_material("m_mouth", (0.55, 0.30, 0.27), 0.62)
	return m


def _parent_local(child, parent):
	"""以父级局部坐标挂接（child 的 location/rotation/scale 即为局部变换）。"""
	bpy.context.view_layer.update()
	child.parent = parent
	child.matrix_parent_inverse = Matrix.Identity(4)
	bpy.context.view_layer.update()


def _bake_rs(ob):
	"""把对象自身旋转/缩放烘进网格（保留位置），供关节局部空间挂接。"""
	bpy.ops.object.select_all(action='DESELECT')
	ob.select_set(True)
	bpy.context.view_layer.objects.active = ob
	bpy.ops.object.transform_apply(location=False, rotation=True, scale=True)


def _band(name, sections, material, segments=28, jag=0.0, thickness=0.006, seed=1):
	"""椭圆截面开口筒带（衣摆/袖口/绑腿/裙摆），sections=[(z, rx, ry, yc)]，末环可撕裂。"""
	rnd = random.Random(seed)
	verts = []
	rings = []
	last = len(sections) - 1
	for si, (z, rx, ry, yc) in enumerate(sections):
		ring = []
		for i in range(segments):
			a = 2.0 * math.pi * i / segments
			if jag > 0.0 and si == last:
				# 平滑多波段撕裂，避免单顶点尖刺（衣摆中央垂出长舌）
				wave = 0.55 + 0.45 * math.sin(a * 3.0 + seed * 1.3)
				zz = z - jag * clampf(wave, 0.0, 1.0)
			else:
				zz = z
			ring.append(len(verts))
			verts.append((math.cos(a) * rx, yc + math.sin(a) * ry, zz))
		rings.append(ring)
	faces = []
	for r in range(len(rings) - 1):
		for i in range(segments):
			j = (i + 1) % segments
			faces.append((rings[r][i], rings[r][j], rings[r + 1][j], rings[r + 1][i]))
	ob = new_mesh_object(name, verts, faces, material, (0, 0, 0), (0, 0, 0),
						 bevel=0.0, smooth=True)
	if thickness > 0.0:
		_add_solidify(ob, thickness)
	return ob


def _belt(name, z, rx, ry, yc, minor, material, major_seg=30):
	"""椭圆腰带/束环（贴住髋部或头部）。"""
	major = (rx + ry) * 0.5
	ob = torus(name, major, minor, (0.0, yc, z), material, major_seg=major_seg, minor_seg=6)
	ob.scale = (rx / major, ry / major, 1.0)
	_bake_rs(ob)
	return ob


def _strap(name, a, b, width, thick, material, bevel=0.003):
	"""两点之间的扁平带（肩带/胸带/绑带），烘焙朝向并保留局部位置。"""
	va, vb = Vector(a), Vector(b)
	d = vb - va
	length = max(d.length, 0.001)
	ob = box(name, (width, thick, length), (0.0, 0.0, 0.0), material,
			 bevel=bevel, bevel_segments=2)
	ob.rotation_mode = 'QUATERNION'
	ob.rotation_quaternion = d.to_track_quat('Z', 'Y')
	ob.location = (va + vb) * 0.5
	_bake_rs(ob)
	return ob


def _player_foot(name, material):
	return ellipsoid(name, 1.0, (0.0, 0.050, -0.886), material,
					 scale=(0.050, 0.100, 0.028), segments=16, rings=9)


# ---------------------------------------------------------------- 卡通贴面五官工具


def _lerp(a, b, t):
	return a + (b - a) * t


def _smoothstep(a, b, x):
	if a == b:
		return 0.0 if x < a else 1.0
	t = clampf((x - a) / (b - a), 0.0, 1.0)
	return t * t * (3.0 - 2.0 * t)


def _deform_head(x, y, z, p):
	"""把单位球面点雕成风格化头骨（脸型参数驱动，五官用同一函数贴面）。"""
	# 下颌宽度与下巴收窄
	if z < 0.0:
		t = min(1.0, -z)
		jaw_env = math.exp(-0.5 * ((t - 0.52) / 0.28) ** 2)
		x *= 1.0 + (p["jaw_w"] - 1.0) * jaw_env
		chin_env = max(0.0, (t - 0.52) / 0.48)
		x *= 1.0 - p["chin_narrow"] * chin_env * chin_env
		z *= p["face_len"]
		# 下巴前突 + 下巴长度
		ch = math.exp(-0.5 * (x / 0.36) ** 2) * math.exp(-0.5 * ((t - 0.78) / 0.17) ** 2)
		y += p["chin"] * 0.085 * ch
		z -= p["chin_drop"] * ch
		# 颧骨/脸颊体量
		for sx in (-1.0, 1.0):
			ck = math.exp(-0.5 * ((x - sx * 0.50) / 0.24) ** 2
						  - 0.5 * ((y - 0.66) / 0.34) ** 2
						  - 0.5 * ((z + 0.12) / 0.20) ** 2)
			x += sx * p["cheek"] * 0.14 * ck
			y += p["cheek"] * 0.045 * ck
			hl = math.exp(-0.5 * ((x - sx * 0.50) / 0.20) ** 2
						  - 0.5 * ((y - 0.68) / 0.30) ** 2
						  - 0.5 * ((z + 0.38) / 0.15) ** 2)
			x -= sx * p["hollow"] * 0.075 * hl
			y -= p["hollow"] * 0.040 * hl
	if y > 0.0:
		# 眉弓
		for sx in (-1.0, 1.0):
			br = math.exp(-0.5 * ((x - sx * 0.30) / 0.30) ** 2
						  - 0.5 * ((y - 0.82) / 0.30) ** 2
						  - 0.5 * ((z - 0.25) / 0.11) ** 2)
			y += p["brow"] * 0.070 * br
			# 眼窝
			sk = math.exp(-0.5 * ((x - sx * 0.35) / 0.22) ** 2
						  - 0.5 * ((y - 0.90) / 0.24) ** 2
						  - 0.5 * ((z - 0.07) / 0.13) ** 2)
			y -= p["socket"] * 0.055 * sk
		# 口鼻区（muzzle）前突
		mz = math.exp(-0.5 * (x / 0.38) ** 2
					  - 0.5 * ((y - 0.82) / 0.30) ** 2
					  - 0.5 * ((z + 0.47) / 0.14) ** 2)
		y += p["muzzle"] * 0.070 * mz
		# 额头饱满度
		fh = math.exp(-0.5 * (x / 0.55) ** 2 - 0.5 * ((y - 0.72) / 0.30) ** 2
					  - 0.5 * ((z - 0.48) / 0.20) ** 2)
		y += 0.018 * fh
	return x, y, z


def _face_dir_point(direction, p, offset=0.0):
	"""方向 → 变形颅骨表面世界坐标；offset 为单位球径向抬升（0.01≈1mm）。"""
	v = Vector(direction)
	if v.length < 1e-6:
		v = Vector((0, 1, 0))
	v.normalize()
	x, y, z = _deform_head(v.x, v.y, v.z, p)
	if offset != 0.0:
		k = 1.0 + offset
		x *= k
		y *= k
		z *= k
	return Vector((x * FACE_BASE[0] * p["sx"],
				   HEAD_CENTER[1] + y * FACE_BASE[1] * p["sy"],
				   HEAD_CENTER[2] + z * FACE_BASE[2] * p["sz"]))


def _face_frame(center_dir):
	c = Vector(center_dir).normalized()
	u = Vector((c.y, -c.x, 0.0))
	if u.length < 1e-5:
		u = Vector((1, 0, 0))
	u.normalize()
	v = u.cross(c).normalized()
	return c, u, v


def _surface_object(name, verts, faces, material, outward=None, smooth=True):
	"""由顶点/面创建贴面或薄壳对象；outward 给定时自动修正面绕序。"""
	me = bpy.data.meshes.new(name)
	me.from_pydata(verts, [], faces)
	me.update()
	if outward is not None and len(faces) > 0 and len(faces[0]) >= 3:
		p0 = Vector(verts[faces[0][0]])
		p1 = Vector(verts[faces[0][1]])
		p2 = Vector(verts[faces[0][2]])
		n = (p1 - p0).cross(p2 - p0)
		if n.x * outward[0] + n.y * outward[1] + n.z * outward[2] < 0.0:
			bm = bmesh.new()
			bm.from_mesh(me)
			bmesh.ops.reverse_faces(bm, faces=bm.faces)
			bm.to_mesh(me)
			bm.free()
			me.update()
	for poly in me.polygons:
		poly.use_smooth = smooth
	ob = bpy.data.objects.new(name, me)
	bpy.context.scene.collection.objects.link(ob)
	me.materials.append(material)
	return ob


def _face_patch(name, center_dir, p, half_w, half_h, tilt_deg, material, offset,
				sx=1.0, segs=24, rings=3, shape_power=1.0):
	"""贴着头骨曲面的椭圆/杏仁形薄片（眼白/虹膜/瞳孔/高光等）。"""
	c, u, v = _face_frame(center_dir)
	ang = -math.radians(tilt_deg) * sx
	ca, sa = math.cos(ang), math.sin(ang)
	u2 = u * ca + v * sa
	v2 = -u * sa + v * ca

	def wpt(uu, vv):
		d = (c + u2 * uu + v2 * vv).normalized()
		return _face_dir_point(d, p, offset)

	verts = [wpt(0.0, 0.0)]
	ring_start = []
	for ri in range(1, rings + 1):
		fr = ri / rings
		ring_start.append(len(verts))
		for j in range(segs):
			th = 2.0 * math.pi * j / segs
			cu = math.cos(th)
			sv = math.sin(th)
			if shape_power != 1.0:
				cu = math.copysign(abs(cu) ** shape_power, cu)
				sv = math.copysign(abs(sv) ** shape_power, sv)
			verts.append(wpt(cu * fr * half_w, sv * fr * half_h))
	faces = []
	first = ring_start[0]
	for j in range(segs):
		faces.append((0, first + j, first + (j + 1) % segs))
	for ri in range(rings - 1):
		a = ring_start[ri]
		b = ring_start[ri + 1]
		for j in range(segs):
			j2 = (j + 1) % segs
			faces.append((a + j, b + j, b + j2, a + j2))
	out = wpt(0.0, 0.0) - Vector(HEAD_CENTER)
	return _surface_object(name, verts, faces, material, (out.x, out.y, out.z))


def _face_curve_band(name, c, u, v, p, coords_fn, thickness, material, offset, segs=20, taper=0.7):
	"""coords_fn(t) -> (u, v) 贴面曲线；沿 v 方向生成带宽（眉毛/胡须）。"""
	verts = []
	faces = []
	for i in range(segs + 1):
		t = i / segs
		uu, vv = coords_fn(t)
		th = thickness * (taper + (1.0 - taper) * max(0.0, math.sin(math.pi * t)) ** 0.5)
		for sign in (-0.5, 0.5):
			d = (c + u * uu + v * (vv + sign * th)).normalized()
			verts.append(_face_dir_point(d, p, offset))
		if i > 0:
			a = (i - 1) * 2
			faces.append((a, a + 2, a + 3, a + 1))
	mid = coords_fn(0.5)
	out = _face_dir_point((c + u * mid[0] + v * mid[1]).normalized(), p, offset) - Vector(HEAD_CENTER)
	return _surface_object(name, verts, faces, material, (out.x, out.y, out.z))


# ---------------------------------------------------------------- 头部与五官（4 套脸型/眼睛/眉毛/鼻子/嘴）

def _build_face_style(m, head, style):
	p = FACE_STYLES[style]
	# 头骨：单位球 UV 细分后按同一雕刻函数变形
	bpy.ops.mesh.primitive_uv_sphere_add(segments=56, ring_count=30, radius=1.0, location=(0, 0, 0))
	face = bpy.context.active_object
	face.name = "Face_%d" % style
	me = face.data
	for v in me.vertices:
		x, y, z = _deform_head(v.co.x, v.co.y, v.co.z, p)
		v.co = Vector((x * FACE_BASE[0] * p["sx"], y * FACE_BASE[1] * p["sy"],
					   z * FACE_BASE[2] * p["sz"]))
	me.update()
	for poly in me.polygons:
		poly.use_smooth = True
	me.materials.append(m["skin"])
	face.location = HEAD_CENTER
	parent_to(face, head)
	# 耳朵（贴合头侧）
	for side, sx in (("L", -1.0), ("R", 1.0)):
		side_pt = _face_dir_point((sx * 1.0, 0.02, 0.02), p, 0.0)
		ear = ellipsoid("Ear" + side, 0.020, (side_pt.x * 0.99, 0.004, 1.650), m["skin"],
						scale=(0.42, 0.78, 0.96), segments=16, rings=10)
		parent_to(ear, head)
		helix = torus("EarHelix" + side, 0.0146, 0.0042, (side_pt.x * 1.01, 0.006, 1.656),
					  m["skin"], rot=(0.0, math.radians(90.0 * sx), math.radians(10.0 * sx)),
					  major_seg=16, minor_seg=6)
		parent_to(helix, head)
		lobe = ellipsoid("EarLobe" + side, 0.009, (side_pt.x * 0.99, 0.006, 1.630), m["skin"],
						 scale=(0.55, 0.80, 0.85), segments=12, rings=8)
		parent_to(lobe, head)
	# 眼睛/眉毛/鼻子/嘴由 build_player 统一按 0..3 号生成


def _top_style(m, root, arms, elbows, key, style):
	"""单套上衣（按躯干 key 生成，袖子/下摆/配件齐全）。"""
	prefix = "Top_%d_" % key

	def N(s):
		return prefix + s

	def _sleeve_cap(side, sx, material, scale=(1.0, 0.98, 1.0), r=0.076):
		owner = arms["L" if sx < 0.0 else "R"]
		cap = ellipsoid(N("sleevecap_%s" % side), r, (-sx * 0.006, 0.002, -0.020),
						material, scale=scale, segments=22, rings=12)
		_parent_local(cap, owner)

	def _sleeve(side, sx, z_hem, r_top, r_hem, material, ragged=0.0, seed=1):
		owner = arms["L" if sx < 0.0 else "R"]
		sl = tube(N("sleeve_%s" % side), z_hem, -0.010, r_hem, r_top,
				  (0.0, 0.0, 0.0), material, segments=20, jag_bottom=ragged,
				  thickness=0.008, seed=seed)
		_parent_local(sl, owner)

	def _fore_sleeve(side, sx, z_hem, r_top, r_hem, material, ragged=0.0, seed=1):
		owner = elbows["L" if sx < 0.0 else "R"]
		cov = ellipsoid(N("elbowsleeve_%s" % side), 0.047, (0.0, 0.002, 0.0),
						material, scale=(1.0, 1.04, 1.0), segments=16, rings=9)
		_parent_local(cov, owner)
		sl = tube(N("foresleeve_%s" % side), z_hem, 0.006, r_hem, r_top,
				  (0.0, 0.0, 0.0), material, segments=18, jag_bottom=ragged,
				  thickness=0.007, seed=seed)
		_parent_local(sl, owner)
		cuff = torus(N("wristcuff_%s" % side), r_hem + 0.002, 0.007,
					 (0.0, 0.0, z_hem), m["trim"], major_seg=14, minor_seg=5)
		_parent_local(cuff, owner)

	def _epaulette(sx, material):
		side = "l" if sx < 0.0 else "r"
		ep = box(N("epaulette_%s" % side), (0.052, 0.115, 0.010),
				 (sx * 0.150, 0.004, 1.452), material, rot=(0.0, sx * 0.12, 0.0),
				 bevel=0.005, bevel_segments=2)
		parent_to(ep, root)
		btn = cylinder(N("epbutton_%s" % side), 0.007, 0.007, 0.007,
					   (sx * 0.176, 0.004, 1.446), m["metal"], segments=10)
		parent_to(btn, root)

	if style == 0:
		parent_to(loft_z(N("body"), [
			(0.955, 0.154, 0.109, 0.002), (1.010, 0.152, 0.106, 0.004),
			(1.090, 0.150, 0.104, 0.006), (1.170, 0.162, 0.112, 0.008),
			(1.250, 0.180, 0.122, 0.010), (1.320, 0.198, 0.134, 0.012),
			(1.375, 0.216, 0.144, 0.012), (1.415, 0.218, 0.146, 0.012),
			(1.445, 0.190, 0.132, 0.014), (1.463, 0.134, 0.106, 0.016),
			(1.476, 0.082, 0.076, 0.016), (1.492, 0.070, 0.062, 0.016),
		], m["upper"], segments=32), root)
		parent_to(_band(N("collar"), [(1.486, 0.074, 0.068, 0.012),
									 (1.528, 0.080, 0.074, 0.010)],
						m["upper"], segments=26, thickness=0.008, seed=32), root)
		for sx in (-1.0, 1.0):
			side = "l" if sx < 0 else "r"
			_epaulette(sx, m["upper"])
			parent_to(_strap(N("strap_lo_%s" % side), (sx * 0.105, 0.096, 1.020),
							 (sx * 0.134, 0.104, 1.240), 0.034, 0.010, m["trim"]), root)
			parent_to(_strap(N("strap_hi_%s" % side), (sx * 0.134, 0.104, 1.240),
							 (sx * 0.150, 0.105, 1.446), 0.034, 0.010, m["trim"]), root)
			parent_to(box(N("strapring_%s" % side), (0.020, 0.010, 0.022),
						  (sx * 0.134, 0.110, 1.240), m["metal"], bevel=0.003), root)
			_sleeve_cap(side, sx, m["upper"])
			_sleeve(side, sx, -0.252, 0.062, 0.055, m["upper"], seed=33)
			cuff = torus(N("sleevecuff_%s" % side), 0.057, 0.010, (0.0, 0.0, -0.250),
						 m["upper"], major_seg=16, minor_seg=5)
			_parent_local(cuff, arms["L" if sx < 0 else "R"])
		parent_to(box(N("patch"), (0.048, 0.008, 0.052), (-0.058, 0.144, 1.272),
					  m["trim"], rot=(0.0, 0.0, 0.18), bevel=0.004), root)
		parent_to(box(N("chestpouch"), (0.056, 0.028, 0.074), (0.124, 0.120, 1.236),
					  m["trim"], rot=(0.0, -0.25, 0.0), bevel=0.006), root)
		parent_to(box(N("chestflap"), (0.060, 0.032, 0.018), (0.124, 0.120, 1.276),
					  m["trim"], rot=(0.0, -0.25, 0.0), bevel=0.004), root)
	elif style == 1:
		parent_to(loft_z(N("body"), [
			(0.665, 0.238, 0.180, 0.004), (0.760, 0.230, 0.172, 0.004),
			(0.860, 0.222, 0.162, 0.004), (0.940, 0.214, 0.152, 0.004),
			(0.992, 0.196, 0.140, 0.006), (1.040, 0.152, 0.108, 0.006),
			(1.120, 0.160, 0.112, 0.008),
			(1.200, 0.172, 0.120, 0.010), (1.280, 0.190, 0.130, 0.012),
			(1.340, 0.208, 0.140, 0.012), (1.390, 0.216, 0.146, 0.012),
			(1.425, 0.218, 0.146, 0.012), (1.452, 0.190, 0.133, 0.014),
			(1.466, 0.134, 0.107, 0.016), (1.478, 0.082, 0.076, 0.016),
			(1.492, 0.070, 0.062, 0.016),
		], m["upper"], segments=32), root)
		parent_to(_band(N("hem"), [(0.668, 0.240, 0.182, 0.004),
								  (0.632, 0.246, 0.187, 0.004),
								  (0.608, 0.243, 0.184, 0.004)],
						m["upper"], segments=32, jag=0.016, thickness=0.008, seed=34), root)
		parent_to(_band(N("cape"), [(1.468, 0.100, 0.089, 0.014),
								   (1.436, 0.160, 0.124, 0.012),
								   (1.372, 0.232, 0.156, 0.012)],
						m["upper"], segments=30, jag=0.016, thickness=0.009, seed=35), root)
		parent_to(_band(N("collar"), [(1.486, 0.076, 0.070, 0.012),
									 (1.538, 0.084, 0.078, 0.010)],
						m["upper"], segments=26, jag=0.008, thickness=0.008, seed=36), root)
		for sx in (-1.0, 1.0):
			side = "l" if sx < 0 else "r"
			_epaulette(sx, m["upper"])
			_sleeve_cap(side, sx, m["upper"], scale=(0.98, 0.97, 0.98), r=0.076)
			_sleeve(side, sx, -0.245, 0.064, 0.057, m["upper"], seed=37)
			_fore_sleeve(side, sx, -0.205, 0.048, 0.044, m["upper"], seed=38)
		parent_to(_belt(N("belt"), 1.020, 0.164, 0.122, 0.006, 0.012, m["trim"]), root)
		parent_to(box(N("buckle"), (0.052, 0.020, 0.038), (0.0, 0.146, 1.020),
					  m["metal"], bevel=0.004), root)
		# 门襟分段贴面（随收腰/下摆曲线外移，不再插进衣身）
		placket_rows = ((0.710, 0.194), (0.840, 0.178), (0.960, 0.164),
						(1.075, 0.132), (1.190, 0.142), (1.305, 0.160), (1.405, 0.174))
		for i, (pz, py) in enumerate(placket_rows):
			parent_to(box(N("placket_%d" % i), (0.026, 0.012, 0.145), (0.0, py, pz),
						  m["trim"], bevel=0.003), root)
		for i, (pz, py) in enumerate(((0.980, 0.154), (1.120, 0.134), (1.270, 0.156))):
			parent_to(box(N("button_%d" % i), (0.018, 0.014, 0.018), (0.052, py, pz),
						  m["metal"], bevel=0.003), root)
	elif style == 2:
		parent_to(loft_z(N("body"), [
			(0.950, 0.150, 0.106, 0.002), (1.020, 0.146, 0.102, 0.004),
			(1.100, 0.150, 0.105, 0.006), (1.180, 0.162, 0.113, 0.008),
			(1.260, 0.178, 0.123, 0.010), (1.330, 0.194, 0.133, 0.012),
			(1.385, 0.204, 0.142, 0.012), (1.420, 0.206, 0.142, 0.012),
			(1.445, 0.180, 0.130, 0.014), (1.462, 0.126, 0.102, 0.016),
			(1.474, 0.076, 0.070, 0.016), (1.490, 0.068, 0.060, 0.016),
		], m["upper"], segments=32), root)
		for sx in (-1.0, 1.0):
			side = "l" if sx < 0 else "r"
			owner = arms["L" if sx < 0 else "R"]
			cap = ellipsoid(N("sleevecap_%s" % side), 0.076, (-sx * 0.003, 0.002, -0.022),
							m["lower"], scale=(0.98, 0.96, 0.98), segments=22, rings=12)
			_parent_local(cap, owner)
			_sleeve(side, sx, -0.145, 0.062, 0.059, m["lower"], ragged=0.018, seed=40)
			parent_to(_strap(N("strap_%s" % side), (sx * 0.112, 0.120, 1.330),
							 (sx * 0.150, 0.096, 1.448), 0.032, 0.008, m["trim"]), root)
		for i, sx in enumerate((-1.0, 1.0)):
			parent_to(box(N("pocket_%d" % i), (0.058, 0.026, 0.064),
						  (sx * 0.074, 0.136, 1.230), m["upper"], bevel=0.005), root)
			parent_to(box(N("flap_%d" % i), (0.062, 0.030, 0.016),
						  (sx * 0.074, 0.136, 1.270), m["trim"], bevel=0.004), root)
		sling_pts = [(0.120, 0.136, 1.350), (0.020, 0.142, 1.220),
					 (-0.100, 0.106, 1.080), (-0.135, 0.066, 0.990)]
		for i in range(len(sling_pts) - 1):
			parent_to(_strap(N("sling_%d" % i), sling_pts[i], sling_pts[i + 1],
							 0.030, 0.008, m["trim"]), root)
	else:
		parent_to(loft_z(N("body"), [
			(0.885, 0.174, 0.122, 0.002), (0.960, 0.174, 0.122, 0.002),
			(1.040, 0.164, 0.116, 0.006), (1.120, 0.168, 0.118, 0.008),
			(1.200, 0.182, 0.128, 0.010), (1.280, 0.198, 0.138, 0.012),
			(1.340, 0.214, 0.146, 0.012), (1.392, 0.220, 0.150, 0.012),
			(1.425, 0.226, 0.150, 0.012), (1.452, 0.196, 0.136, 0.014),
			(1.468, 0.136, 0.108, 0.016), (1.478, 0.084, 0.078, 0.016),
			(1.492, 0.072, 0.064, 0.016),
		], m["upper"], segments=32), root)
		parent_to(_band(N("hem"), [(0.888, 0.176, 0.124, 0.002),
								  (0.858, 0.182, 0.128, 0.002),
								  (0.838, 0.178, 0.125, 0.002)],
						m["upper"], segments=32, jag=0.016, thickness=0.008, seed=41), root)
		parent_to(_band(N("cape"), [(1.470, 0.102, 0.090, 0.014),
								   (1.438, 0.166, 0.128, 0.012),
								   (1.368, 0.244, 0.162, 0.012)],
						m["upper"], segments=30, jag=0.020, thickness=0.010, seed=42), root)
		parent_to(_band(N("collar"), [(1.486, 0.078, 0.072, 0.012),
									 (1.542, 0.090, 0.082, 0.010)],
						m["upper"], segments=26, jag=0.012, thickness=0.009, seed=43), root)
		for sx in (-1.0, 1.0):
			side = "l" if sx < 0 else "r"
			_sleeve_cap(side, sx, m["upper"], scale=(0.99, 0.97, 0.99), r=0.077)
			_sleeve(side, sx, -0.250, 0.066, 0.059, m["upper"], ragged=0.010, seed=44)
			_fore_sleeve(side, sx, -0.210, 0.050, 0.045, m["upper"], seed=45)
		parent_to(box(N("kangaroo"), (0.146, 0.028, 0.100), (0.0, 0.142, 1.030),
					  m["upper"], bevel=0.008), root)
		parent_to(box(N("kangarooflap"), (0.150, 0.032, 0.018), (0.0, 0.142, 1.086),
					  m["trim"], bevel=0.005), root)
		for sx in (-1.0, 1.0):
			side = "l" if sx < 0 else "r"
			parent_to(_strap(N("draw_%s" % side), (sx * 0.045, 0.170, 1.432),
							 (sx * 0.052, 0.180, 1.320), 0.012, 0.012, m["trim"],
							 bevel=0.004), root)
			parent_to(cylinder(N("drawtip_%s" % side), 0.009, 0.009, 0.020,
							   (sx * 0.052, 0.182, 1.310), m["metal"], segments=8), root)


def _bottom_style(m, root, leg_scales, hip_root, key, style):
	prefix = "Bottom_%d_" % key

	def N(s):
		return prefix + s

	for side, sx in (("l", 1.0), ("r", -1.0)):
		owner = leg_scales["L" if side == "l" else "R"]
		if style == 0:
			_parent_local(_band(N("leg_%s" % side), [
				(0.020, 0.090, 0.096, 0.0), (-0.120, 0.094, 0.100, 0.0),
				(-0.260, 0.088, 0.094, 0.0), (-0.380, 0.073, 0.078, 0.0),
				(-0.460, 0.067, 0.072, 0.0), (-0.580, 0.067, 0.073, -0.004),
				(-0.700, 0.059, 0.065, 0.0), (-0.848, 0.052, 0.058, 0.0),
			], m["lower"], segments=22, jag=0.016, thickness=0.006, seed=50), owner)
			_parent_local(_band(N("knee_%s" % side), [
				(-0.385, 0.075, 0.080, 0.0), (-0.495, 0.073, 0.078, 0.0),
			], m["trim"], segments=20, thickness=0.004, seed=51), owner)
			_parent_local(box(N("pocket_%s" % side), (0.034, 0.066, 0.082),
							  (sx * 0.082, 0.012, -0.250), m["trim"], bevel=0.006), owner)
			_parent_local(box(N("pocketflap_%s" % side), (0.036, 0.070, 0.020),
							  (sx * 0.082, 0.012, -0.204), m["trim"], bevel=0.004), owner)
			if side == "l":
				_parent_local(box(N("thighpouch_%s" % side), (0.058, 0.032, 0.082),
								  (0.028, 0.088, -0.245), m["trim"], bevel=0.007), owner)
				_parent_local(box(N("thighflap_%s" % side), (0.062, 0.036, 0.018),
								  (0.028, 0.088, -0.200), m["trim"], bevel=0.004), owner)
		elif style == 1:
			_parent_local(_band(N("leg_%s" % side), [
				(0.020, 0.092, 0.098, 0.0), (-0.100, 0.100, 0.106, 0.0),
				(-0.220, 0.102, 0.108, 0.0), (-0.300, 0.098, 0.104, 0.0),
			], m["lower"], segments=22, jag=0.020, thickness=0.007, seed=52), owner)
			_parent_local(box(N("pocket_%s" % side), (0.034, 0.060, 0.070),
							  (sx * 0.090, 0.010, -0.170), m["trim"], bevel=0.006), owner)
			_parent_local(_band(N("wrap_%s" % side), [
				(-0.470, 0.060, 0.065, 0.0), (-0.580, 0.056, 0.061, 0.0),
				(-0.700, 0.051, 0.056, 0.0), (-0.858, 0.045, 0.050, 0.0),
			], m["trim"], segments=18, jag=0.010, thickness=0.006, seed=53), owner)
			_parent_local(torus(N("ridge_%s_0" % side), 0.054, 0.005,
								(0.0, 0.0, -0.620), m["trim"], major_seg=14, minor_seg=5), owner)
			_parent_local(torus(N("ridge_%s_1" % side), 0.050, 0.005,
								(0.0, 0.0, -0.745), m["trim"], major_seg=14, minor_seg=5), owner)
			# 裸露膝部皮肤（取代会穿模的整条基础腿）
			_parent_local(loft_z(N("kneeskin_%s" % side), [
				(-0.220, 0.070, 0.076, 0.0), (-0.300, 0.066, 0.072, 0.0),
				(-0.400, 0.060, 0.066, 0.0), (-0.490, 0.052, 0.058, 0.0),
			], m["skin"], segments=18), owner)
		elif style == 3:
			_parent_local(_band(N("leg_%s" % side), [
				(0.020, 0.094, 0.100, 0.0), (-0.140, 0.102, 0.110, 0.0),
				(-0.300, 0.098, 0.106, 0.0), (-0.460, 0.090, 0.098, 0.0),
				(-0.580, 0.080, 0.088, 0.0), (-0.660, 0.072, 0.080, 0.0),
			], m["lower"], segments=22, jag=0.014, thickness=0.006, seed=54), owner)
			_parent_local(box(N("kneepad_%s" % side), (0.078, 0.030, 0.090),
							  (0.0, 0.078, -0.440), m["trim"], bevel=0.010), owner)
			_parent_local(_band(N("wrap_%s" % side), [
				(-0.640, 0.062, 0.068, 0.0), (-0.720, 0.055, 0.061, 0.0),
				(-0.858, 0.048, 0.054, 0.0),
			], m["trim"], segments=18, thickness=0.006, seed=55), owner)
			_parent_local(torus(N("ridge_%s" % side), 0.053, 0.005,
								(0.0, 0.0, -0.740), m["trim"], major_seg=14, minor_seg=5), owner)
	if style == 2:
		_parent_local(_band(N("skirt"), [
			(-0.020, 0.160, 0.112, 0.0), (-0.160, 0.180, 0.126, 0.0),
			(-0.300, 0.200, 0.140, 0.0),
		], m["lower"], segments=28, jag=0.024, thickness=0.006, seed=56), hip_root)
		_parent_local(_band(N("under"), [
			(-0.260, 0.190, 0.133, 0.0), (-0.420, 0.196, 0.137, 0.0),
		], m["trim"], segments=26, jag=0.020, thickness=0.005, seed=57), hip_root)
		# 裙腰不加外凸腰带，避免穿长外套时从两侧顶出
		for side, sx in (("l", 1.0), ("r", -1.0)):
			owner = leg_scales["L" if side == "l" else "R"]
			_parent_local(loft_z(N("legskin_%s" % side), [
				(-0.360, 0.068, 0.075, 0.0), (-0.440, 0.060, 0.066, 0.0),
				(-0.550, 0.056, 0.062, 0.0), (-0.660, 0.050, 0.056, 0.0),
				(-0.775, 0.044, 0.050, 0.0), (-0.860, 0.040, 0.046, 0.0),
			], m["skin"], segments=18), owner)


def _shoe_style(m, root, leg_scales, key, style):
	prefix = "Shoes_%d_" % key

	def N(s):
		return prefix + s

	for side, sx in (("l", 1.0), ("r", -1.0)):
		owner = leg_scales["L" if side == "l" else "R"]
		if style == 0:
			_parent_local(box(N("body_%s" % side), (0.096, 0.220, 0.078),
							  (0.0, 0.055, -0.874), m["shoe"], bevel=0.018,
							  bevel_segments=3), owner)
			_parent_local(box(N("sole_%s" % side), (0.104, 0.228, 0.020),
							  (0.0, 0.058, -0.909), m["trim"], bevel=0.006), owner)
			for i, py in enumerate((0.040, 0.090)):
				_parent_local(box(N("strap_%s_%d" % (side, i)), (0.098, 0.014, 0.009),
								  (0.0, py, -0.845), m["trim"], bevel=0.003), owner)
			_parent_local(tube(N("shaft_%s" % side), -0.858, -0.720, 0.050, 0.056,
							   (0.0, 0.0, 0.0), m["shoe"], segments=16, thickness=0.007,
							   seed=64), owner)
			_parent_local(torus(N("top_%s" % side), 0.057, 0.009, (0.0, 0.0, -0.718),
								m["trim"], major_seg=14, minor_seg=5), owner)
		elif style == 1:
			_parent_local(tube(N("shaft_%s" % side), -0.858, -0.600, 0.058, 0.064,
							   (0.0, 0.0, 0.0), m["shoe"], segments=18, thickness=0.008,
							   seed=60), owner)
			_parent_local(torus(N("top_%s" % side), 0.067, 0.011, (0.0, 0.0, -0.598),
								m["trim"], major_seg=16, minor_seg=6), owner)
			_parent_local(box(N("body_%s" % side), (0.098, 0.222, 0.082),
							  (0.0, 0.055, -0.872), m["shoe"], bevel=0.018,
							  bevel_segments=3), owner)
			_parent_local(box(N("sole_%s" % side), (0.106, 0.232, 0.024),
							  (0.0, 0.058, -0.906), m["trim"], bevel=0.006), owner)
			for i, pz in enumerate((-0.660, -0.735)):
				_parent_local(torus(N("strap_%s_%d" % (side, i)), 0.063, 0.007,
									(0.0, 0.0, pz), m["trim"], major_seg=16, minor_seg=5), owner)
				_parent_local(box(N("buckle_%s_%d" % (side, i)), (0.018, 0.012, 0.016),
								  (sx * 0.060, 0.030, pz), m["metal"], bevel=0.003), owner)
		elif style == 2:
			_parent_local(box(N("body_%s" % side), (0.102, 0.228, 0.084),
							  (0.0, 0.055, -0.870), m["shoe"], bevel=0.018,
							  bevel_segments=3), owner)
			_parent_local(box(N("toe_%s" % side), (0.086, 0.050, 0.040),
							  (0.0, 0.158, -0.890), m["metal"], bevel=0.012,
							  bevel_segments=2), owner)
			_parent_local(box(N("sole_%s" % side), (0.110, 0.238, 0.028),
							  (0.0, 0.058, -0.904), m["trim"], bevel=0.007), owner)
			_parent_local(tube(N("shaft_%s" % side), -0.858, -0.700, 0.060, 0.064,
							   (0.0, 0.0, 0.0), m["shoe"], segments=16, thickness=0.008,
							   seed=61), owner)
			_parent_local(torus(N("top_%s" % side), 0.066, 0.009, (0.0, 0.0, -0.698),
								m["trim"], major_seg=14, minor_seg=5), owner)
			for i, py in enumerate((0.090, 0.130)):
				_parent_local(box(N("lace_%s_%d" % (side, i)), (0.100, 0.014, 0.009),
								  (0.0, py, -0.856), m["trim"], bevel=0.003), owner)
			for i, px in enumerate((-0.026, 0.0, 0.026)):
				_parent_local(ellipsoid(N("rivet_%s_%d" % (side, i)), 0.006,
										(px, 0.184, -0.884), m["metal"],
										segments=8, rings=5), owner)
		else:
			_parent_local(box(N("body_%s" % side), (0.088, 0.205, 0.070),
							  (0.0, 0.050, -0.880), m["shoe"], bevel=0.016,
							  bevel_segments=2), owner)
			_parent_local(box(N("sole_%s" % side), (0.096, 0.215, 0.018),
							  (0.0, 0.058, -0.906), m["trim"], bevel=0.005), owner)
			for i, py in enumerate((0.030, 0.075, 0.115)):
				_parent_local(box(N("wrap_%s_%d" % (side, i)), (0.106, 0.016, 0.010),
								  (0.0, py, -0.844), m["trim"], bevel=0.003), owner)
			_parent_local(torus(N("cuff_%s" % side), 0.050, 0.007, (0.0, 0.0, -0.822),
								m["trim"], major_seg=14, minor_seg=5), owner)
			_parent_local(tube(N("ankle_%s" % side), -0.862, -0.812, 0.047, 0.050,
							   (0.0, 0.0, 0.0), m["trim"], segments=16, thickness=0.006,
							   seed=63), owner)


# ---------------------------------------------------------------- 体型/服装轮廓变形（统一驱动全身与服装）

def _profile_scale(prof, z):
	keys = [(0.78, prof["hip"]), (0.94, prof["hip"]), (1.14, prof["waist"]),
			(1.32, prof["chest"]), (1.42, prof["shoulder"]), (1.50, prof["neck"])]
	if z <= keys[0][0]:
		return keys[0][1]
	if z >= keys[-1][0]:
		return keys[-1][1]
	for i in range(len(keys) - 1):
		z0, f0 = keys[i]
		z1, f1 = keys[i + 1]
		if z <= z1:
			return _lerp(f0, f1, _smoothstep(z0, z1, z))
	return keys[-1][1]


def _torso_warp_world(w, prof):
	x, y, z = w.x, w.y, w.z
	f = _profile_scale(prof, z)
	x *= f
	y = 0.010 + (y - 0.010) * f
	if prof["bust"] > 0.0 and y > 0.0:
		front = _smoothstep(0.005, 0.060, y)
		for sx in (-1.0, 1.0):
			b = math.exp(-0.5 * ((x - sx * 0.073) / 0.060) ** 2
						 - 0.5 * ((z - 1.292) / 0.066) ** 2)
			y += prof["bust"] * 0.058 * b * front
	if prof["butt"] > 0.0 and y < 0.0:
		back = _smoothstep(0.005, 0.055, -y)
		for sx in (-1.0, 1.0):
			b = math.exp(-0.5 * ((x - sx * 0.064) / 0.058) ** 2
						 - 0.5 * ((z - 0.955) / 0.060) ** 2)
			y -= prof["butt"] * 0.040 * b * back
	return Vector((x, y, z))


def _leg_scale(prof, z):
	thigh = prof["thigh"]
	calf = prof["calf"]
	keys = [(0.06, thigh), (-0.22, thigh * 0.96), (-0.42, (thigh + calf) * 0.5),
			(-0.60, calf), (-0.80, calf * 0.90), (-0.96, calf * 0.84)]
	if z >= keys[0][0]:
		return keys[0][1]
	if z <= keys[-1][0]:
		return keys[-1][1]
	for i in range(len(keys) - 1):
		z0, f0 = keys[i]
		z1, f1 = keys[i + 1]
		if z >= z1:
			t = (z0 - z) / (z0 - z1)
			return _lerp(f0, f1, t * t * (3.0 - 2.0 * t))
	return keys[-1][1]


def _capture_begin():
	bpy.context.view_layer.update()
	return set(bpy.data.objects)


def _capture_meshes(before):
	bpy.context.view_layer.update()
	return [o for o in bpy.data.objects if o not in before and o.type == 'MESH']


def _warp_objects(objs, prof):
	bpy.context.view_layer.update()
	for ob in objs:
		if ob.type != 'MESH':
			continue
		# 祖先定位
		cur = ob.parent
		joint = None
		zone = "root"
		center = (0.0, 0.0)
		while cur is not None:
			nm = cur.name
			if nm in ("HandL", "HandR"):
				joint = cur
				zone = "hand"
				break
			if nm in ("ElbowL", "ElbowR"):
				joint = cur
				zone = "elbow"
				break
			if nm in ("ArmL", "ArmR"):
				joint = cur
				zone = "arm"
				break
			if nm in ("LegScaleL", "LegScaleR"):
				joint = cur
				zone = "leg"
				break
			cur = cur.parent
		mw = ob.matrix_world.copy()
		inv = mw.inverted()
		if zone == "root":
			for v in ob.data.vertices:
				v.co = inv @ _torso_warp_world(mw @ v.co, prof)
		else:
			jw = joint.matrix_world.copy()
			jinv = jw.inverted()
			if zone == "leg":
				for v in ob.data.vertices:
					p = jinv @ (mw @ v.co)
					f = _leg_scale(prof, p.z)
					p.x *= f
					p.y *= f
					v.co = inv @ (jw @ p)
			else:
				f = prof["arm"] if zone == "arm" else prof["forearm"]
				for v in ob.data.vertices:
					p = jinv @ (mw @ v.co)
					p.x *= f
					p.y -= center[1]
					p.y *= f
					p.y += center[1]
					v.co = inv @ (jw @ p)
		ob.data.update()


def _build_torso_variant(m, t, prof, root, arms, elbows, hands, legs, leg_scales, hip_root, head):
	prefix = "Torso_%d_" % t

	def N(s):
		return prefix + s

	# 基础躯干（玩家模式由上衣覆盖隐藏，NPC 模式作身体着色）
	torso = loft_z(N("BodyTorso"), [
		(0.86, 0.134, 0.094, 0.000), (0.92, 0.142, 0.100, 0.002),
		(1.00, 0.124, 0.090, 0.004), (1.08, 0.128, 0.094, 0.006),
		(1.16, 0.140, 0.102, 0.008), (1.24, 0.156, 0.114, 0.010),
		(1.31, 0.174, 0.124, 0.012), (1.36, 0.188, 0.130, 0.012),
		(1.40, 0.196, 0.132, 0.012), (1.425, 0.194, 0.128, 0.012),
		(1.450, 0.158, 0.112, 0.014), (1.466, 0.102, 0.086, 0.016),
		(1.474, 0.064, 0.058, 0.016),
	], m["torso"], segments=32)
	parent_to(torso, root)
	parent_to(cylinder(N("BodyNeck"), 0.057, 0.052, 0.125, (0.0, 0.012, 1.503),
					   m["skin"], segments=18), root)
	for i, (sz, sr, sy) in enumerate(((1.496, 0.078, 0.004), (1.508, 0.072, 0.003))):
		w = torus(N("GearScarf_%d" % i), sr, 0.010, (0.0, sy, sz), m["trim"],
				  major_seg=22, minor_seg=6)
		w.scale = (1.0, 0.88, 1.0)
		_bake_rs(w)
		parent_to(w, root)
	parent_to(capsule_between(N("GearScarfTail"), (0.030, -0.072, 1.500),
							  (0.056, -0.108, 1.352), 0.015, m["trim"], segments=10, rings=6), root)

	# 手臂
	for side, sx in (("L", -1.0), ("R", 1.0)):
		arm = arms[side]
		elbow = elbows[side]
		hand = hands[side]
		delt = ellipsoid(N("ArmDeltoid" + side), 1.0, (0.0, 0.002, -0.040), m["arm"],
						 scale=(0.058, 0.060, 0.070), segments=22, rings=12)
		_parent_local(delt, arm)
		upper = loft_z(N("ArmUpper" + side), [
			(0.020, 0.053, 0.056, 0.001), (-0.070, 0.051, 0.054, 0.002),
			(-0.150, 0.046, 0.048, 0.001), (-0.230, 0.040, 0.042, 0.0),
			(-0.258, 0.038, 0.040, 0.0),
		], m["arm"], segments=20)
		_parent_local(upper, arm)
		ball = ellipsoid(N("ElbowBall" + side), 0.041, (0.0, 0.002, 0.0), m["skin"],
						 scale=(1.0, 1.05, 1.0), segments=16, rings=9)
		_parent_local(ball, elbow)
		fore = loft_z(N("ArmFore" + side), [
			(0.012, 0.043, 0.045, 0.0), (-0.060, 0.046, 0.048, 0.0),
			(-0.140, 0.038, 0.040, 0.0), (-0.200, 0.032, 0.034, 0.0),
			(-0.238, 0.029, 0.031, 0.0),
		], m["skin"], segments=18)
		_parent_local(fore, elbow)
		for wi, wz in enumerate((-0.150, -0.196)):
			wrap = torus(N("GearWristWrap%s_%d" % (side, wi)), 0.038 - wi * 0.003, 0.006,
						 (0.0, 0.0, wz), m["trim"], major_seg=14, minor_seg=5)
			_parent_local(wrap, elbow)
		cuff = torus(N("GearGloveCuff" + side), 0.035, 0.008, (0.0, 0.0, -0.006),
					 m["trim"], major_seg=14, minor_seg=6)
		_parent_local(cuff, hand)
		palm = ellipsoid(N("HandMesh" + side), 1.0, (0.0, 0.004, -0.052), m["trim"],
						 scale=(0.040, 0.044, 0.058), segments=16, rings=10)
		_parent_local(palm, hand)
		for fi in range(4):
			fx = (fi - 1.5) * 0.020
			finger = capsule_between(N("GloveFinger%s_%d" % (side, fi)),
									 (fx, 0.008, -0.092), (fx, 0.018, -0.128),
									 0.0095, m["trim"], segments=10, rings=6)
			_parent_local(finger, hand)
		thumb = capsule_between(N("GloveThumb" + side), (-sx * 0.028, 0.024, -0.042),
								(-sx * 0.040, 0.044, -0.078), 0.011, m["trim"],
								segments=10, rings=6)
		_parent_local(thumb, hand)

	# 腿与脚（基础腿在玩家模式隐藏，由下装及裸露皮肤件接替）
	for side, sx in (("L", 1.0), ("R", -1.0)):
		owner = leg_scales[side]
		limb = loft_z(N("LegMesh" + side), [
			(0.020, 0.080, 0.086, 0.0), (-0.100, 0.074, 0.080, 0.0),
			(-0.240, 0.065, 0.071, 0.0), (-0.380, 0.056, 0.061, 0.0),
			(-0.440, 0.052, 0.057, 0.002), (-0.520, 0.052, 0.060, -0.004),
			(-0.620, 0.049, 0.062, -0.008), (-0.720, 0.043, 0.051, -0.004),
			(-0.820, 0.035, 0.040, 0.0), (-0.890, 0.031, 0.036, 0.0),
		], m["legs"], segments=22)
		_parent_local(limb, owner)
		knee = ellipsoid(N("Knee" + side), 1.0, (0.0, 0.014, -0.442), m["legs"],
						 scale=(0.056, 0.058, 0.052), segments=16, rings=9)
		_parent_local(knee, owner)
		_parent_local(_player_foot(N("Foot" + side), m["foot"]), owner)

	# 髋部裤腰/裆部（下装同色过渡；不另加外挂腰带/侧袋，避免穿外套或裙装时穿模）
	_parent_local(loft_z(N("HipBase"), [
		(0.000, 0.140, 0.100, 0.0), (0.035, 0.148, 0.105, 0.0),
		(0.070, 0.146, 0.104, 0.002), (0.105, 0.134, 0.097, 0.004),
	], m["lower"], segments=26), hip_root)

def _catmull_points(pts, sub=2):
	src = [Vector(p) for p in pts]
	out = [src[0]]
	for i in range(len(src) - 1):
		p0 = src[max(0, i - 1)]
		p1 = src[i]
		p2 = src[i + 1]
		p3 = src[min(len(src) - 1, i + 2)]
		for k in range(1, sub + 1):
			t = k / sub
			t2 = t * t
			t3 = t2 * t
			out.append(0.5 * ((2.0 * p1) + (-p0 + p2) * t
							  + (2.0 * p0 - 5.0 * p1 + 4.0 * p2 - p3) * t2
							  + (-p0 + 3.0 * p1 - 3.0 * p2 + p3) * t3))
	return out


def _hair_lock(name, pts, radii, material, segs=8, flat=0.66, sub=2):
	"""沿曲线生成的锥形发束（根粗尖细、椭圆截面贴合头骨），保证与发帽相连。"""
	pts_v = [Vector(p) for p in pts]
	sm = _catmull_points(pts_v, sub)
	if isinstance(radii, (int, float)):
		rs = [float(radii)] * len(sm)
	else:
		rr = list(radii)
		rs = []
		for i in range(len(rr) - 1):
			for k in range(sub):
				rs.append(_lerp(rr[i], rr[i + 1], k / sub))
		rs.append(rr[-1])
	n = len(sm)
	cent = Vector(HEAD_CENTER)
	tangents = []
	for i in range(n):
		if i == 0:
			t = sm[1] - sm[0]
		elif i == n - 1:
			t = sm[-1] - sm[-2]
		else:
			t = sm[i + 1] - sm[i - 1]
		tangents.append(t.normalized() if t.length > 1e-6 else Vector((0, 0, -1)))
	normal = (sm[0] - cent)
	normal = normal - tangents[0] * normal.dot(tangents[0])
	if normal.length < 1e-4:
		normal = Vector((0, 1, 0))
	normal.normalize()
	verts = []
	rings = []
	for i in range(n):
		if i > 0:
			if tangents[i - 1].dot(tangents[i]) < 0.999999:
				q = tangents[i - 1].rotation_difference(tangents[i])
				normal = q @ normal
			normal = normal - tangents[i] * normal.dot(tangents[i])
			if normal.length < 1e-5:
				normal = Vector((0, 0, 1))
			normal.normalize()
		side = tangents[i].cross(normal).normalized()
		ring = []
		r = rs[i]
		for j in range(segs):
			a = 2.0 * math.pi * j / segs
			off = normal * (math.cos(a) * r * flat) + side * (math.sin(a) * r * 1.08)
			ring.append(len(verts))
			verts.append(sm[i] + off)
		rings.append(ring)
	faces = []
	for i in range(n - 1):
		for j in range(segs):
			k = (j + 1) % segs
			faces.append((rings[i][j], rings[i][k], rings[i + 1][k], rings[i + 1][j]))
	faces.append(tuple(reversed(rings[0])))
	faces.append(tuple(rings[-1]))
	ob = new_mesh_object(name, verts, faces, material, (0, 0, 0), (0, 0, 0),
						 bevel=0.0, smooth=True)
	return ob


def _orient_radially(ob, center=(0.0, 0.008, 1.66)):
	me = ob.data
	me.update()
	c = Vector(center)
	score = 0.0
	for poly in me.polygons:
		vi = list(poly.vertices)
		if len(vi) < 3:
			continue
		a = me.vertices[vi[0]].co
		b = me.vertices[vi[1]].co
		d = me.vertices[vi[2]].co
		nrm = (b - a).cross(d - a)
		mid = (a + b + d) / 3.0
		score += nrm.dot(mid - c)
	if score < 0.0:
		bm = bmesh.new()
		bm.from_mesh(me)
		bmesh.ops.reverse_faces(bm, faces=bm.faces)
		bm.to_mesh(me)
		bm.free()
		me.update()


def _hair_curtain(name, m, head, z_top, z_bot, phi_deg, rx_top, rx_bot, ry_top, ry_bot,
				  yc_top, yc_bot, wave_amp=0.0, wave_cycles=1.0, wave_phase=0.0,
				  ridge=0.0, ridge_n=4, thickness=0.009, segs=26, rows=13,
				  curl_in=0.0, flare=0.0, tip_jag=0.010, seed=1):
	"""连续披发/后发幕：从颅顶发帽向下包裹后脑与两侧，可带大波浪、发束沟槽与内扣。"""
	verts = []
	faces = []
	skull_span = 0.17
	for r in range(rows):
		s = r / (rows - 1)
		z_row = _lerp(z_top, z_bot, s)
		t_skull = _smoothstep(0.0, 1.0, min(1.0, (z_top - z_row) / skull_span))
		rx = _lerp(rx_top, rx_bot, t_skull) + flare * s * s
		ry = _lerp(ry_top, ry_bot, t_skull) + flare * 0.65 * s * s
		if curl_in > 0.0:
			ci = curl_in * _smoothstep(0.70, 1.0, s)
			rx = max(0.03, rx - ci)
			ry = max(0.02, ry - ci * 0.65)
		yc = _lerp(yc_top, yc_bot, t_skull) - flare * 0.15 * s
		for c in range(segs + 1):
			u = c / segs * 2.0 - 1.0
			ang = u * math.radians(phi_deg)
			dx = math.sin(ang)
			dy = -math.cos(ang)
			wave = wave_amp * math.sin(math.tau * wave_cycles * s + wave_phase + u * 1.35)
			ridge_f = 1.0 + ridge * math.sin(ang * ridge_n + s * 2.4 + seed)
			x = dx * max(0.02, rx + wave) * ridge_f
			y = yc + dy * max(0.015, ry + wave * 0.62) * ridge_f
			z = z_row
			if r == rows - 1:
				z -= tip_jag * (0.5 + 0.5 * math.sin(u * 7.0 + seed * 1.7))
			verts.append((x, y, z))
	for r in range(rows - 1):
		for c in range(segs):
			a = r * (segs + 1) + c
			b = a + 1
			c2 = a + segs + 2
			d2 = a + segs + 1
			faces.append((a, b, c2, d2))
	ob = _surface_object(name, verts, faces, m["hair"], None)
	_orient_radially(ob, HEAD_CENTER)
	if thickness > 0.0:
		_add_solidify(ob, thickness)
	parent_to(ob, head)
	return ob


def _build_hair_all(m, head):
	hair_loc = (0.0, 0.004, 1.658)
	made = {}

	def cap(style, scale, seed):
		ob = hair_cap("Hair_%d_cap" % style, m["hair"], hair_loc, scale, seed=seed)
		parent_to(ob, head)
		return ob

	def lock(style, tag, pts, radii, flat=0.66, segs=8, sub=2):
		ob = _hair_lock("Hair_%d_%s" % (style, tag), pts, radii, m["hair"],
						segs=segs, flat=flat, sub=sub)
		parent_to(ob, head)
		return ob

	def tie(style, tag, major_r, minor_r, loc, rot=(0.0, 0.0, 0.0)):
		t = torus("Hair_%d_%s" % (style, tag), major_r, minor_r, loc, m["trim"],
				  rot=rot, major_seg=12, minor_seg=5)
		parent_to(t, head)
		return t

	def curtain(style, tag, **kw):
		return _hair_curtain("Hair_%d_%s" % (style, tag), m, head, **kw)

	def front_y(x, z, off=0.009):
		## 前额颅面近似 + 发束厚度：让刘海真正贴在额头外表面而不是埋进头里
		a = max(0.0, 1.0 - (x / 0.086) ** 2 - ((z - 1.66) / 0.122) ** 2)
		return 0.008 + 0.106 * math.sqrt(a) + off

	def fringe(style, n, z0, y0, len, spread, seed=0, flat=0.58):
		## 沿前额发际生出的刘海/碎发：根部插入发帽，发梢贴在额头前方
		_ = y0
		for i in range(n):
			u = (i / max(1, n - 1) * 2.0 - 1.0) if n > 1 else 0.0
			px = u * spread
			ln = len * (0.75 + 0.25 * math.sin(i * 2.3 + seed))
			xm = px * 0.95
			xt = px * 1.06 + 0.005 * math.sin(i * 1.7 + seed)
			root = (px * 0.72, front_y(px * 0.72, z0 + 0.012, 0.002) - 0.020, z0 + 0.012)
			mid = (xm, front_y(xm, z0 - ln * 0.45, 0.008), z0 - ln * 0.45)
			tip = (xt, front_y(xt, z0 - ln, 0.006), z0 - ln)
			lock(style, "fringe_%d" % i, [root, mid, tip],
				 [0.014, 0.011, 0.0028], flat=flat, segs=7, sub=2)

	def side_lock(style, side, sx, z_tip, out=0.010, rad=0.016, tag=None, front=0.040):
		## 面颊两侧框脸发束：从太阳穴/发帽根部长垂
		tag = tag if tag is not None else "side_%s" % side
		p0 = (sx * 0.070, front - 0.006, 1.704)
		p1 = (sx * (0.082 + out * 0.5), front + 0.010, 1.655)
		p2 = (sx * (0.082 + out), front + 0.006, 1.590)
		p3 = (sx * (0.078 + out * 0.6), front - 0.002, z_tip)
		lock(style, tag, [p0, p1, p2, p3],
			 [rad * 1.05, rad, rad * 0.72, 0.0035], flat=0.62, segs=8, sub=2)

	# 0 光头：无发件

	# 1 短寸：贴合发帽 + 极短碎刘海
	cap(1, (0.094, 0.110, 0.123), 11)
	for i, px in enumerate((-0.044, -0.015, 0.016, 0.044)):
		lock(1, "buzz_%d" % i,
			 [(px * 0.75, front_y(px * 0.75, 1.732, 0.000) - 0.012, 1.732),
			  (px, front_y(px, 1.714, 0.006), 1.714),
			  (px * 1.06, front_y(px * 1.06, 1.694, 0.004), 1.694)],
			 [0.012, 0.009, 0.0035], flat=0.5, segs=7, sub=2)
	for side, sx in (("l", -1.0), ("r", 1.0)):
		lock(1, "burn_%s" % side, [(sx * 0.078, 0.026, 1.700), (sx * 0.082, 0.024, 1.664)],
			 [0.011, 0.0035], flat=0.55, segs=7, sub=2)

	# 2 中乱发：后脑体积 + 两侧外翘发束 + 蓬松刘海（保留测试节点 tuft_l_w0）
	cap(2, (0.097, 0.113, 0.126), 12)
	curtain(2, "back", z_top=1.704, z_bot=1.555, phi_deg=108, rx_top=0.058, rx_bot=0.098,
			ry_top=0.022, ry_bot=0.070, yc_top=-0.018, yc_bot=-0.050, wave_amp=0.006,
			wave_cycles=0.8, wave_phase=0.8, ridge=0.055, ridge_n=5, thickness=0.008, seed=12)
	lock(2, "tuft_l", [(-0.078, 0.016, 1.704), (-0.096, 0.006, 1.684), (-0.108, -0.020, 1.662)],
		 [0.021, 0.017, 0.0045], flat=0.65, segs=8)
	lock(2, "tuft_l_w0", [(-0.073, 0.020, 1.702), (-0.090, 0.004, 1.678), (-0.099, -0.017, 1.664)],
		 [0.010, 0.008, 0.0025], flat=0.55, segs=7)
	lock(2, "tuft_r", [(0.078, 0.016, 1.704), (0.096, 0.006, 1.684), (0.108, -0.020, 1.662)],
		 [0.021, 0.017, 0.0045], flat=0.65, segs=8)
	lock(2, "tuft_r_w0", [(0.073, 0.020, 1.702), (0.090, 0.004, 1.678), (0.099, -0.017, 1.664)],
		 [0.010, 0.008, 0.0025], flat=0.55, segs=7)
	lock(2, "crown_l", [(-0.045, 0.020, 1.730), (-0.070, 0.010, 1.706), (-0.092, -0.022, 1.690)],
		 [0.018, 0.015, 0.004], flat=0.62)
	lock(2, "crown_r", [(0.045, 0.020, 1.730), (0.070, 0.010, 1.706), (0.092, -0.022, 1.690)],
		 [0.018, 0.015, 0.004], flat=0.62)
	fringe(2, 5, 1.720, 0.074, 0.060, 0.062, seed=2)

	# 3 长发：连续披肩发幕 + 两层面颊侧发
	cap(3, (0.098, 0.114, 0.127), 13)
	curtain(3, "back", z_top=1.706, z_bot=1.350, phi_deg=110, rx_top=0.062, rx_bot=0.098,
			ry_top=0.024, ry_bot=0.066, yc_top=-0.020, yc_bot=-0.058, wave_amp=0.007,
			wave_cycles=1.1, wave_phase=0.4, ridge=0.060, ridge_n=5, flare=0.012,
			thickness=0.010, seed=13)
	for side, sx in (("l", -1.0), ("r", 1.0)):
		side_lock(3, side, sx, 1.430, out=0.014, rad=0.017, front=0.040)
		side_lock(3, side + "_w", sx, 1.470, out=0.004, rad=0.009, front=0.046,
				  tag="strand_%s" % side)
	fringe(3, 4, 1.720, 0.072, 0.042, 0.056, seed=3)

	# 4 蓬松：多层外翻发束自帽顶放射
	cap(4, (0.101, 0.117, 0.129), 14)
	for i, ang in enumerate((0.35, 0.95, 1.55, 2.15, 2.75, 3.35, 3.95, 4.55, 5.15, 5.75)):
		px = math.cos(ang) * 0.072
		py = math.sin(ang) * 0.060 + 0.004
		pz = 1.712 + 0.012 * math.sin(ang * 2.0)
		tx = math.cos(ang) * 0.132
		ty = math.sin(ang) * 0.116 + 0.004
		tz = 1.680 + 0.020 * math.sin(ang * 3.0 + 0.6)
		lock(4, "puff_%d" % i,
			 [(px * 0.7, py * 0.7, pz + 0.008), (px, py, pz), ((px + tx) * 0.5, (py + ty) * 0.5, (pz + tz) * 0.5 + 0.012), (tx, ty, tz)],
			 [0.020, 0.022, 0.017, 0.0045], flat=0.72, segs=8)
	fringe(4, 5, 1.718, 0.076, 0.052, 0.064, seed=4)

	# 5 马尾：高后马尾 + 发圈 + 刘海（3 束叠层动态发尾）
	cap(5, (0.093, 0.109, 0.122), 15)
	lock(5, "tail_main", [(0.0, -0.058, 1.706), (0.0, -0.090, 1.690), (0.006, -0.122, 1.620), (-0.004, -0.114, 1.552), (0.004, -0.092, 1.505)],
		 [0.025, 0.026, 0.024, 0.017, 0.004], flat=0.72, segs=9)
	lock(5, "tail_l", [(-0.010, -0.060, 1.704), (-0.018, -0.094, 1.678), (-0.020, -0.124, 1.602), (-0.012, -0.104, 1.535)],
		 [0.015, 0.014, 0.011, 0.003], flat=0.6, segs=8)
	lock(5, "tail_r", [(0.010, -0.060, 1.704), (0.020, -0.092, 1.678), (0.024, -0.118, 1.610), (0.016, -0.098, 1.548)],
		 [0.015, 0.014, 0.011, 0.003], flat=0.6, segs=8)
	tie(5, "tie", 0.026, 0.008, (0.0, -0.078, 1.692), rot=(math.radians(70.0), 0.0, 0.0))
	fringe(5, 4, 1.722, 0.074, 0.045, 0.056, seed=5)

	# 6 两侧铲青：紧贴侧发帽 + 顶部向后梳的束状发
	cap(6, (0.089, 0.105, 0.117), 16)
	for i, px in enumerate((-0.044, -0.016, 0.014, 0.044)):
		lock(6, "sweep_%d" % i,
			 [(px * 0.7, 0.070, 1.720), (px, 0.052, 1.734), (px * 1.05, -0.010, 1.730), (px * 1.10, -0.076, 1.704)],
			 [0.013, 0.015, 0.014, 0.004], flat=0.55, segs=8)
	for side, sx in (("l", -1.0), ("r", 1.0)):
		lock(6, "burn_%s" % side, [(sx * 0.076, 0.030, 1.698), (sx * 0.080, 0.022, 1.658)],
			 [0.010, 0.003], flat=0.5, segs=7)

	# 7 背头：全部向后梳的层叠发束
	cap(7, (0.093, 0.109, 0.121), 17)
	for i, px in enumerate((-0.050, -0.025, 0.0, 0.025, 0.050)):
		lock(7, "back_%d" % i,
			 [(px * 0.75, 0.078, 1.712), (px, 0.070, 1.740), (px * 1.08, 0.012, 1.742), (px * 1.12, -0.070, 1.716), (px * 1.10, -0.094, 1.680)],
			 [0.013, 0.016, 0.016, 0.012, 0.0035], flat=0.52, segs=8)
	for side, sx in (("l", -1.0), ("r", 1.0)):
		lock(7, "burn_%s" % side, [(sx * 0.078, 0.026, 1.698), (sx * 0.082, 0.018, 1.656)],
			 [0.010, 0.003], flat=0.5, segs=7)

	# 8 狼尾：顶部短发帽 + 后颈长发幕 + 两侧碎发
	cap(8, (0.095, 0.111, 0.124), 18)
	curtain(8, "tail", z_top=1.700, z_bot=1.438, phi_deg=96, rx_top=0.056, rx_bot=0.088,
			ry_top=0.022, ry_bot=0.058, yc_top=-0.020, yc_bot=-0.058, wave_amp=0.008,
			wave_cycles=1.0, wave_phase=0.2, ridge=0.070, ridge_n=5, flare=0.014,
			thickness=0.009, seed=18)
	for side, sx in (("l", -1.0), ("r", 1.0)):
		lock(8, "spike_%s" % side, [(sx * 0.064, 0.010, 1.704), (sx * 0.086, -0.006, 1.688), (sx * 0.096, -0.038, 1.660)],
			 [0.018, 0.015, 0.004], flat=0.6)
		lock(8, "burn_%s" % side, [(sx * 0.078, 0.026, 1.700), (sx * 0.082, 0.020, 1.650)],
			 [0.010, 0.003], flat=0.5, segs=7)
	fringe(8, 4, 1.722, 0.074, 0.040, 0.054, seed=8)

	# 9 碎盖：不规则短碎刘海 + 顶部翘发
	cap(9, (0.094, 0.110, 0.123), 19)
	fringe(9, 6, 1.722, 0.074, 0.058, 0.066, seed=9)
	for i, px in enumerate((-0.032, 0.006, 0.038)):
		lock(9, "top_%d" % i, [(px, 0.034, 1.730), (px * 1.08, 0.006, 1.734), (px * 1.26, -0.028, 1.722)],
			 [0.013, 0.012, 0.0035], flat=0.55)
	for side, sx in (("l", -1.0), ("r", 1.0)):
		lock(9, "burn_%s" % side, [(sx * 0.078, 0.026, 1.700), (sx * 0.082, 0.022, 1.654)],
			 [0.010, 0.003], flat=0.5, segs=7)

	# 10 长直发：连续中分披肩幕 + 两道贴颊直发
	cap(10, (0.098, 0.114, 0.127), 20)
	curtain(10, "back", z_top=1.706, z_bot=1.338, phi_deg=112, rx_top=0.064, rx_bot=0.096,
			ry_top=0.024, ry_bot=0.062, yc_top=-0.020, yc_bot=-0.060, wave_amp=0.003,
			wave_cycles=0.5, wave_phase=0.2, ridge=0.045, ridge_n=5, flare=0.014,
			thickness=0.010, seed=20)
	for side, sx in (("l", -1.0), ("r", 1.0)):
		lock(10, "part_%s" % side,
			 [(sx * 0.010, front_y(0.010, 1.730, 0.000) - 0.008, 1.730),
			  (sx * 0.042, front_y(0.042, 1.708, 0.010), 1.708),
			  (sx * 0.072, 0.060, 1.662), (sx * 0.078, 0.032, 1.560), (sx * 0.074, 0.022, 1.452)],
			 [0.016, 0.018, 0.016, 0.013, 0.0035], flat=0.60, segs=8)
		side_lock(10, side, sx, 1.430, out=0.012, rad=0.014, front=0.036)

	# 11 双马尾：两侧高马尾束 + 发圈 + 刘海
	cap(11, (0.094, 0.110, 0.123), 21)
	for side, sx in (("l", -1.0), ("r", 1.0)):
		tie(11, "tie_%s" % side, 0.020, 0.0065, (sx * 0.079, -0.020, 1.700),
			rot=(0.0, math.radians(90.0), 0.0))
		lock(11, "tail_a_%s" % side,
			 [(sx * 0.068, -0.024, 1.700), (sx * 0.096, -0.036, 1.676), (sx * 0.116, -0.052, 1.605), (sx * 0.120, -0.060, 1.520), (sx * 0.112, -0.050, 1.452)],
			 [0.022, 0.023, 0.020, 0.015, 0.004], flat=0.68, segs=9)
		lock(11, "tail_b_%s" % side,
			 [(sx * 0.072, -0.028, 1.698), (sx * 0.100, -0.044, 1.662), (sx * 0.114, -0.062, 1.590), (sx * 0.116, -0.070, 1.508)],
			 [0.014, 0.015, 0.012, 0.003], flat=0.58, segs=8)
	fringe(11, 4, 1.722, 0.074, 0.044, 0.056, seed=11)

	# 12 丸子头：盘绕发髻 + 发圈 + 侧刘海
	cap(12, (0.093, 0.109, 0.121), 22)
	bun_c = Vector((0.0, -0.086, 1.724))
	tie(12, "tie", 0.028, 0.006, (0.0, -0.062, 1.712), rot=(math.radians(72.0), 0.0, 0.0))
	for i in range(6):
		a0 = i * math.tau / 6.0
		a1 = a0 + 0.95
		a2 = a0 + 1.85
		pts = [
			bun_c + Vector((math.cos(a0) * 0.022, math.sin(a0) * 0.022, -0.010)),
			bun_c + Vector((math.cos(a1) * 0.040, math.sin(a1) * 0.040, 0.004)),
			bun_c + Vector((math.cos(a2) * 0.038, math.sin(a2) * 0.038, 0.022)),
			bun_c + Vector((math.cos(a2 + 0.7) * 0.020, math.sin(a2 + 0.7) * 0.020, 0.034)),
		]
		lock(12, "coil_%d" % i, pts, [0.016, 0.019, 0.016, 0.004], flat=0.64, segs=8)
	lock(12, "root", [(0.0, -0.058, 1.696), (0.0, -0.084, 1.710), (0.0, -0.094, 1.726)],
		 [0.022, 0.022, 0.014], flat=0.7, segs=8)
	fringe(12, 4, 1.722, 0.074, 0.040, 0.055, seed=12)

	# 13 波波头：齐肩内扣连续发幕 + 内侧发束 + 刘海
	cap(13, (0.096, 0.112, 0.125), 23)
	curtain(13, "back", z_top=1.704, z_bot=1.548, phi_deg=120, rx_top=0.064, rx_bot=0.100,
			ry_top=0.024, ry_bot=0.064, yc_top=-0.018, yc_bot=-0.030, wave_amp=0.003,
			wave_cycles=0.6, wave_phase=0.5, ridge=0.050, ridge_n=5, curl_in=0.020,
			thickness=0.009, seed=23)
	for side, sx in (("l", -1.0), ("r", 1.0)):
		lock(13, "side_%s" % side,
			 [(sx * 0.070, 0.030, 1.700), (sx * 0.086, 0.032, 1.652), (sx * 0.090, 0.022, 1.596), (sx * 0.078, 0.014, 1.556)],
			 [0.018, 0.021, 0.019, 0.005], flat=0.65, segs=8)
		lock(13, "side_in_%s" % side,
			 [(sx * 0.088, 0.004, 1.668), (sx * 0.094, -0.006, 1.610), (sx * 0.080, -0.014, 1.556)],
			 [0.019, 0.022, 0.006], flat=0.66, segs=8)
	fringe(13, 5, 1.720, 0.074, 0.036, 0.060, seed=13)

	# 14 侧马尾：右侧高马尾束 + 发圈 + 侧刘海
	cap(14, (0.094, 0.110, 0.123), 24)
	tie(14, "tie", 0.021, 0.006, (0.080, -0.012, 1.694), rot=(0.0, math.radians(90.0), 0.0))
	lock(14, "tail_a", [(0.068, -0.018, 1.692), (0.092, -0.032, 1.676), (0.108, -0.050, 1.600), (0.104, -0.066, 1.510), (0.096, -0.062, 1.446)],
		 [0.021, 0.022, 0.019, 0.014, 0.004], flat=0.68, segs=9)
	lock(14, "tail_b", [(0.072, -0.020, 1.690), (0.100, -0.040, 1.656), (0.110, -0.062, 1.580), (0.098, -0.076, 1.500)],
		 [0.014, 0.015, 0.012, 0.003], flat=0.58, segs=8)
	lock(14, "tail_c", [(0.064, -0.024, 1.688), (0.086, -0.046, 1.640), (0.092, -0.066, 1.566)],
		 [0.011, 0.010, 0.003], flat=0.55, segs=7)
	side_lock(14, "l", -1.0, 1.520, out=0.006, rad=0.013, front=0.042)
	fringe(14, 4, 1.722, 0.074, 0.042, 0.056, seed=14)

	# 15 大波浪：连续波浪发幕（不分离、不裂开）+ 两侧波浪长发束 + 后层叠浪
	cap(15, (0.099, 0.115, 0.128), 25)
	curtain(15, "wave", z_top=1.706, z_bot=1.344, phi_deg=114, rx_top=0.066, rx_bot=0.102,
			ry_top=0.024, ry_bot=0.066, yc_top=-0.020, yc_bot=-0.058, wave_amp=0.016,
			wave_cycles=2.3, wave_phase=0.45, ridge=0.075, ridge_n=5, flare=0.014,
			thickness=0.010, seed=25)
	lock(15, "wave_back_l", [(-0.030, -0.046, 1.700), (-0.052, -0.070, 1.640), (-0.046, -0.086, 1.570), (-0.062, -0.078, 1.500), (-0.052, -0.062, 1.436), (-0.064, -0.050, 1.392)],
		 [0.026, 0.027, 0.024, 0.021, 0.015, 0.004], flat=0.7, segs=9)
	lock(15, "wave_back_r", [(0.030, -0.046, 1.700), (0.052, -0.070, 1.640), (0.046, -0.086, 1.570), (0.062, -0.078, 1.500), (0.052, -0.062, 1.436), (0.064, -0.050, 1.392)],
		 [0.026, 0.027, 0.024, 0.021, 0.015, 0.004], flat=0.7, segs=9)
	for side, sx in (("l", -1.0), ("r", 1.0)):
		lock(15, "wave_side_%s" % side,
			 [(sx * 0.068, 0.034, 1.704), (sx * 0.088, 0.040, 1.654), (sx * 0.080, 0.036, 1.598), (sx * 0.094, 0.026, 1.536), (sx * 0.084, 0.016, 1.476), (sx * 0.090, 0.008, 1.418)],
			 [0.019, 0.022, 0.020, 0.018, 0.012, 0.004], flat=0.64, segs=9)
		lock(15, "wave_wisp_%s" % side,
			 [(sx * 0.080, 0.020, 1.680), (sx * 0.096, 0.014, 1.606), (sx * 0.086, 0.004, 1.536), (sx * 0.094, -0.006, 1.468)],
			 [0.010, 0.011, 0.009, 0.0025], flat=0.55, segs=7)
	fringe(15, 4, 1.722, 0.072, 0.046, 0.058, seed=15)

	# 16 高马尾：头顶高位束尾 + 发圈 + 利落刘海
	cap(16, (0.093, 0.109, 0.121), 26)
	tie(16, "tie", 0.022, 0.006, (0.0, -0.066, 1.730), rot=(math.radians(76.0), 0.0, 0.0))
	lock(16, "tail_main", [(0.0, -0.058, 1.730), (0.0, -0.086, 1.740), (0.008, -0.112, 1.688), (-0.004, -0.114, 1.610), (0.004, -0.100, 1.525), (0.0, -0.084, 1.468)],
		 [0.023, 0.024, 0.022, 0.018, 0.012, 0.0035], flat=0.7, segs=9)
	lock(16, "tail_l", [(-0.012, -0.060, 1.728), (-0.024, -0.088, 1.724), (-0.026, -0.112, 1.660), (-0.014, -0.106, 1.580), (-0.010, -0.092, 1.528)],
		 [0.015, 0.016, 0.014, 0.010, 0.003], flat=0.58, segs=8)
	lock(16, "tail_r", [(0.012, -0.060, 1.728), (0.024, -0.088, 1.724), (0.028, -0.108, 1.666), (0.018, -0.100, 1.592)],
		 [0.015, 0.016, 0.013, 0.003], flat=0.58, segs=8)
	fringe(16, 4, 1.722, 0.074, 0.040, 0.054, seed=16)

	# 17 齐刘海波波：内扣短波波幕 + 齐刘海发束
	cap(17, (0.097, 0.113, 0.125), 27)
	curtain(17, "back", z_top=1.704, z_bot=1.548, phi_deg=116, rx_top=0.064, rx_bot=0.100,
			ry_top=0.024, ry_bot=0.064, yc_top=-0.018, yc_bot=-0.030, wave_amp=0.0025,
			wave_cycles=0.5, wave_phase=0.3, ridge=0.045, ridge_n=5, curl_in=0.018,
			thickness=0.009, seed=27)
	for side, sx in (("l", -1.0), ("r", 1.0)):
		lock(17, "side_%s" % side,
			 [(sx * 0.072, 0.028, 1.700), (sx * 0.088, 0.028, 1.652), (sx * 0.092, 0.018, 1.596), (sx * 0.080, 0.010, 1.556)],
			 [0.018, 0.020, 0.018, 0.005], flat=0.64, segs=8)
	for i in range(7):
		u = (i / 6.0 * 2.0 - 1.0)
		px = u * 0.060
		ln = 0.050 - abs(u) * 0.008
		lock(17, "bang_%d" % i,
			 [(px * 0.85, front_y(px * 0.85, 1.728, 0.000) - 0.010, 1.728),
			  (px, front_y(px, 1.706, 0.009), 1.706),
			  (px * 1.04, front_y(px * 1.04, 1.718 - ln * 0.82, 0.007), 1.718 - ln * 0.82)],
			 [0.013, 0.013, 0.0035], flat=0.52, segs=7)

	# 18 编发：贴后脑连续编辫（交叠发束）+ 发绳 + 侧发
	cap(18, (0.094, 0.110, 0.122), 28)
	for i in range(8):
		t = i / 7.0
		z = _lerp(1.628, 1.438, t)
		yc = _lerp(-0.074, -0.048, t)
		sw = math.sin(i * math.pi) * 0.014 * (1 if i % 2 == 0 else -1)
		lock(18, "braid_%d" % i,
			 [(sw * 0.4, yc + 0.010, z + 0.022), (sw + 0.016, yc - 0.010, z + 0.006), (sw * 0.3, yc - 0.006, z - 0.014), (-sw * 0.6, yc + 0.006, z - 0.024)],
			 [0.017 - t * 0.005, 0.021 - t * 0.006, 0.018 - t * 0.005, 0.005], flat=0.7, segs=8, sub=2)
	tie(18, "tie", 0.016, 0.005, (0.0, -0.046, 1.436), rot=(math.radians(12.0), 0.0, 0.0))
	for side, sx in (("l", -1.0), ("r", 1.0)):
		side_lock(18, side, sx, 1.510, out=0.006, rad=0.013, front=0.042)
	fringe(18, 4, 1.722, 0.074, 0.040, 0.054, seed=18)

	# 19 短卷发：密集卷曲发束自帽顶/两侧向外卷出（全部根部连接发帽）
	cap(19, (0.100, 0.116, 0.128), 29)
	cur_specs = []
	for row, (zc, base_r, n) in enumerate(((1.704, 0.104, 6), (1.668, 0.116, 8), (1.632, 0.108, 8))):
		for k in range(n):
			ang = (k + (0.35 if row == 1 else 0.0)) / n * math.tau + row * 0.35
			cur_specs.append((ang, zc + 0.008 * math.sin(ang * 2.0 + row), base_r))
	kept = 0
	for i, (ang, zc, rr) in enumerate(cur_specs):
		# 避开正脸/眼睛区域，卷发只从两侧、后脑与发际外缘卷出（额头交给刘海发束）
		if math.sin(ang) > 0.28 and abs(math.cos(ang)) < 0.84:
			continue
		dx0 = math.cos(ang)
		dy0 = math.sin(ang)
		root = (dx0 * 0.070, dy0 * 0.064 + 0.004, zc + 0.010)
		crest = (dx0 * rr, dy0 * rr * 0.92 + 0.004, zc + 0.010)
		mid = (dx0 * (rr + 0.020) + math.cos(ang + 1.1) * 0.011,
			   dy0 * (rr + 0.018) * 0.92 + math.sin(ang + 1.1) * 0.011 + 0.004,
			   zc - 0.010)
		tip = (dx0 * (rr + 0.010) + math.cos(ang + 2.2) * 0.016,
			   dy0 * (rr + 0.008) * 0.92 + math.sin(ang + 2.2) * 0.016 + 0.004,
			   zc - 0.032)
		lock(19, "curl_%d" % kept, [root, crest, mid, tip],
			 [0.013, 0.016, 0.014, 0.003], flat=0.76, segs=8, sub=2)
		kept += 1
	fringe(19, 5, 1.720, 0.072, 0.036, 0.058, seed=19)




def _build_features_for_all_faces(m, head):
	"""按 4 套脸型 × 4 套五官样式生成贴面五官。
	节点命名：Face 组只显示当前脸型（Face_<fs>），其五官通过名称后缀 _f<fs> 区分；
	CharacterModel 按当前脸型筛选；为保持旧测试接口，脸型 0 的节点名不带后缀。
	"""
	for fs, fp in enumerate(FACE_STYLES):
		suffix = "" if fs == 0 else "_f%d" % fs
		# 眼睛
		for style, es in enumerate(EYE_STYLES):
			for side, sx in (("l", -1.0), ("r", 1.0)):
				center = Vector((sx * 0.345, 0.925, 0.070)).normalized()
				c, u, v = _face_frame(center)
				ang = -math.radians(es["tilt"]) * sx
				ca, sa = math.cos(ang), math.sin(ang)
				u2 = u * ca + v * sa
				v2 = -u * sa + v * ca
				white = _face_patch("Eyes_%d_white_%s%s" % (style, side, suffix), center, fp,
									es["w"], es["h"], es["tilt"], m["sclera"], 0.010,
									sx=sx, segs=20, rings=2, shape_power=0.82)
				parent_to(white, head)
				iris_r = min(es["h"] * 1.08, es["w"] * 0.72)
				iris = _face_patch("Eyes_%d_iris_%s%s" % (style, side, suffix), center, fp,
								   iris_r, iris_r * 0.96, es["tilt"], m["eye"], 0.015,
								   sx=sx, segs=14, rings=1)
				parent_to(iris, head)
				pupil = _face_patch("Eyes_%d_pupil_%s%s" % (style, side, suffix), center, fp,
									iris_r * 0.46, iris_r * 0.46, es["tilt"], m["pupil"],
									0.019, sx=sx, segs=10, rings=1)
				parent_to(pupil, head)
				if es["sparkle"]:
					hc = (center + u2 * (-es["h"] * 0.36) + v2 * (es["h"] * 0.42)).normalized()
					hl = _face_patch("Eyes_%d_hl_%s%s" % (style, side, suffix), hc, fp,
									 es["h"] * 0.16, es["h"] * 0.16, 0.0, m["sclera"],
									 0.023, sx=sx, segs=10, rings=1)
					parent_to(hl, head)
				lverts = []
				lfaces = []
				lsegs = 14
				for i in range(lsegs + 1):
					t = _lerp(0.10 * math.pi, 0.90 * math.pi, i / lsegs)
					ct = math.cos(t)
					st = math.sin(t)
					for rr in (0.97, 1.0 + es["lash"] * max(st, 0.0) ** 0.7):
						du = ct * es["w"] * rr
						dv = st * es["h"] * rr
						d = (c + u2 * du + v2 * dv).normalized()
						lverts.append(_face_dir_point(d, fp, 0.022))
					if i > 0:
						a = (i - 1) * 2
						lfaces.append((a, a + 2, a + 3, a + 1))
				if es["flick"]:
					tip_d = (c + u2 * (es["w"] * 1.22) + v2 * (es["h"] * 0.38)).normalized()
					tip = _face_dir_point(tip_d, fp, 0.022)
					base = len(lverts)
					lverts.extend([
						_face_dir_point((c + u2 * (es["w"] * 0.92) + v2 * (es["h"] * 0.95)).normalized(), fp, 0.022),
						_face_dir_point((c + u2 * (es["w"] * 1.0) + v2 * (es["h"] * 0.55)).normalized(), fp, 0.022),
						tip,
					])
					lfaces.append((base, base + 1, base + 2))
				out = _face_dir_point(center, fp, 0.022) - Vector(HEAD_CENTER)
				lash = _surface_object("Eyes_%d_lash_%s%s" % (style, side, suffix), lverts, lfaces,
									   m["hair"], (out.x, out.y, out.z))
				parent_to(lash, head)
		# 眉毛
		for style, bs in enumerate(BROW_STYLES):
			for side, sx in (("l", -1.0), ("r", 1.0)):
				center = Vector((sx * 0.345, 0.925, 0.070)).normalized()
				c, u, v = _face_frame(center)

				def coords(t, bs=bs, sx=sx):
					lat = _lerp(bs["lat0"], bs["lat1"], t)
					vert = bs["base_v"] + bs["slope"] * (t - 0.5) + bs["arch"] * math.sin(math.pi * t)
					return lat * sx, vert

				brow = _face_curve_band("Brows_%d_%s%s" % (style, side, suffix), c, u, v, fp,
										coords, bs["thick"], m["hair"], 0.014, segs=18,
										taper=bs["taper"])
				parent_to(brow, head)
		# 鼻子（贴合面 + 向前隆起，根部/鼻翼/鼻底高度渐变到 0）
		for style, ns in enumerate(NOSE_STYLES):
			rows = 14
			cols = 11
			verts = []
			faces = []
			for r in range(rows):
				t = r / (rows - 1)
				zc = _lerp(ns["z_top"], ns["z_bot"], t)
				w = ns["w_top"] + (ns["w_tip"] - ns["w_top"]) * _smoothstep(0.0, 0.78, t)
				w += ns["wing"] * math.exp(-0.5 * ((t - 0.88) / 0.075) ** 2)
				w *= 1.0 - 0.22 * _smoothstep(0.93, 1.0, t)
				if t < ns["peak"]:
					u = t / ns["peak"]
					prof = u * u * (3.0 - 2.0 * u)
				else:
					u = (t - ns["peak"]) / (1.0 - ns["peak"])
					prof = 1.0 - u * u * (3.0 - 2.0 * u)
				hh = ns["height"] * prof
				hh *= 1.0 + ns["hook"] * math.exp(-0.5 * ((t - 0.52) / 0.17) ** 2)
				z_loc = zc + ns["upturn"] * _smoothstep(0.75, 1.0, t)
				for cidx in range(cols):
					uu = cidx / (cols - 1) * 2.0 - 1.0
					d = Vector((uu * w, 0.93, z_loc)).normalized()
					base = _face_dir_point(d, fp, ns["base_off"])
					# 鼻翼微鼓：中部圆润，边缘收平
					shape = max(0.0, 1.0 - abs(uu) ** 2.1)
					verts.append((base.x, base.y + hh * shape, base.z))
			for r in range(rows - 1):
				for cidx in range(cols - 1):
					a = r * cols + cidx
					b = a + 1
					c2 = a + cols + 1
					d2 = a + cols
					faces.append((a, b, c2, d2))
			nose = _surface_object("Nose_%d%s" % (style, suffix), verts, faces, m["skin"],
								   (0.0, 1.0, 0.0))
			parent_to(nose, head)
		# 嘴巴（贴面唇形 + 可选胡须）
		for style, ms in enumerate(MOUTH_STYLES):
			center = Vector((0.0, 0.88, -0.47)).normalized()
			c, u, v = _face_frame(center)

			def line_v(t, ms=ms):
				return ms["smile"] * (t * t - 0.42)

			def shape_v(t, ms=ms):
				x = max(-1.0, min(1.0, t))
				return max(0.0, 1.0 - x * x) ** 0.62

			def bow_factor(t, ms=ms):
				x = abs(t)
				return (1.0 - ms["bow"] * 0.30 * math.exp(-0.5 * (x / 0.16) ** 2)
						+ ms["bow"] * 0.16 * math.exp(-0.5 * ((x - 0.32) / 0.17) ** 2))

			hseg = 14
			vrows = 3
			for upper in (True, False):
				verts = []
				faces = []
				for ri in range(vrows):
					s = ri / (vrows - 1)
					for i in range(hseg + 1):
						t = i / hseg * 2.0 - 1.0
						th = (ms["upper"] if upper else ms["lower"]) * shape_v(t)
						if upper:
							th *= bow_factor(t)
						lv = line_v(t)
						vv = lv + (th * s if upper else -th * s)
						uu = t * ms["half_w"] + 0.5 * th * (0.0 if upper else 0.0)
						d = (c + u * (t * ms["half_w"]) + v * vv).normalized()
						pw = ms["pout"] * shape_v(t) * math.sin(math.pi * s) ** 0.8
						base = _face_dir_point(d, fp, 0.008)
						verts.append((base.x, base.y + pw, base.z))
				for ri in range(vrows - 1):
					for i in range(hseg):
						a = ri * (hseg + 1) + i
						b = a + 1
						c2 = a + hseg + 1 + 1
						d2 = a + hseg + 1
						faces.append((a, b, c2, d2))
				lip = _surface_object("Mouth_%d_%s%s" % (style, "upper" if upper else "lower", suffix),
									  verts, faces, m["mouth"], (0.0, 1.0, 0.0))
				parent_to(lip, head)
			if ms["beard"] > 0:
				# 小胡子（上唇上方）：0=无 / 1=短须+山羊须 / 2=络腮胡 / 3=八字胡
				mw = ms["half_w"] * (0.96 if ms["beard"] == 1 else (1.14 if ms["beard"] == 2 else 1.12))
				thick = 0.050 if ms["beard"] == 1 else (0.074 if ms["beard"] == 2 else 0.062)
				mverts = []
				mfaces = []
				msegs = 14
				for i in range(msegs + 1):
					t = i / msegs * 2.0 - 1.0
					x = max(-1.0, min(1.0, t))
					sh = max(0.0, 1.0 - x * x) ** 0.45
					vv0 = line_v(t) + ms["upper"] * bow_factor(t) * max(0.0, 1.0 - x * x) ** 0.62 + (0.006 if ms["beard"] == 3 else 0.010)
					curl_up = 0.020 * (abs(t) ** 1.5) * (1.0 if ms["beard"] == 2 else (1.15 if ms["beard"] == 3 else 0.6))
					vv_c = vv0 + curl_up
					th = thick * sh
					for sign in (-0.5, 0.5):
						d = (c + u * (t * mw) + v * (vv_c + sign * th)).normalized()
						mverts.append(_face_dir_point(d, fp, 0.028 if ms["beard"] == 3 else 0.022))
					if i > 0:
						a = (i - 1) * 2
						mfaces.append((a, a + 2, a + 3, a + 1))
				mo = _surface_object("Mouth_%d_moustache%s" % (style, suffix), mverts, mfaces,
									 m["hair"], (0.0, 1.0, 0.0))
				parent_to(mo, head)
				# 下巴/下颌胡须（贴面网格）
				bcols = 13
				brows = 5
				bverts = []
				bfaces = []
				if ms["beard"] == 3:
					x_span = 0.0
					def ztop(x): return -0.56
					def zbot(x): return -0.56
				elif ms["beard"] == 1:
					x_span = 0.22
					def ztop(x, x_span=x_span): return -0.560 + 0.055 * (x / x_span) ** 2
					def zbot(x, x_span=x_span): return -0.755 + 0.045 * (x / x_span) ** 2
				else:
					x_span = 0.58
					def ztop(x):
						ax = abs(x)
						return -0.560 + 0.43 * _smoothstep(0.24, 0.58, ax)
					def zbot(x):
						ax = abs(x)
						return -0.780 + 0.20 * (ax / 0.58) ** 1.6
				for ri in range(brows if ms["beard"] != 3 else 0):
					s = ri / (brows - 1)
					for ci in range(bcols):
						x = _lerp(-x_span, x_span, ci / (bcols - 1))
						if ms["beard"] == 1:
							x *= 1.0 - 0.34 * s
						zt = ztop(x)
						zb = zbot(x)
						z = _lerp(zt, zb, s)
						yy = max(0.06, 1.0 - x * x - z * z) ** 0.5
						d = Vector((x, yy, z)).normalized()
						bverts.append(_face_dir_point(d, fp, 0.013))
				for ri in range(brows - 1):
					for ci in range(bcols - 1):
						a = ri * bcols + ci
						b = a + 1
						c2 = a + bcols + 1
						d2 = a + bcols
						bfaces.append((a, b, c2, d2))
				if ms["beard"] != 3:
					beard = _surface_object("Mouth_%d_beard%s" % (style, suffix), bverts, bfaces,
											m["hair"], (0.0, 1.0, 0.0))
					parent_to(beard, head)


def build_player():
	"""玩家分件角色（V4.0 Stylized Realism 卡通捏脸版）。
	节点契约保持：ModelRoot → Head / ArmL,R → ElbowL,R → HandL,R / LegL,R → LegScaleL,R / HipRoot。
	Torso_<0..3> 为完整身体（除头外全部统一建模，2 男 2 女卡通夸张体型）；
	Top/Bottom/Shoes 按 躯干*4+款式 共 16 套生成并随同体型轮廓变形；
	Face/Eyes/Brows/Nose/Mouth 各 4 款（2 男 2 女），五官贴面雕刻，附带脸型后缀的内层对象。
	"""
	m = _player_materials()
	root = empty("ModelRoot", (0, 0, 0))
	arms = {}
	elbows = {}
	hands = {}
	legs = {}
	leg_scales = {}
	for side, sx in (("L", -1.0), ("R", 1.0)):
		arm = empty("Arm" + side, (sx * PLAYER_SHOULDER_X, 0.0, PLAYER_SHOULDER_Y),
					rot=(0.0, math.radians(-18.0 * sx), 0.0))
		parent_to(arm, root)
		elbow = empty("Elbow" + side, (0.0, 0.0, -PLAYER_UPPER_LEN))
		_parent_local(elbow, arm)
		hand = empty("Hand" + side, (0.0, 0.0, -PLAYER_FORE_LEN))
		_parent_local(hand, elbow)
		arms[side] = arm
		elbows[side] = elbow
		hands[side] = hand
	for side, sx in (("L", 1.0), ("R", -1.0)):
		leg = empty("Leg" + side, (sx * PLAYER_HIP_X, 0.0, PLAYER_LEG_LEN))
		parent_to(leg, root)
		ls = empty("LegScale" + side, (0.0, 0.0, 0.0))
		_parent_local(ls, leg)
		legs[side] = leg
		leg_scales[side] = ls
	hip_root = empty("HipRoot", (0.0, 0.0, PLAYER_LEG_LEN))
	parent_to(hip_root, root)
	head = empty("Head", HEAD_CENTER)
	parent_to(head, root)

	# 头部四套脸型 + 头发 + 四套贴面五官
	for style in range(4):
		_build_face_style(m, head, style)
	_build_hair_all(m, head)
	_build_features_for_all_faces(m, head)

	# 四套完整身体（除头以外）
	for t, prof in enumerate(TORSO_PROFILES):
		before = _capture_begin()
		_build_torso_variant(m, t, prof, root, arms, elbows, hands, legs, leg_scales, hip_root, head)
		_warp_objects(_capture_meshes(before), prof)

	# 服装：4 体型 × 4 款式
	for t, prof in enumerate(TORSO_PROFILES):
		for style in range(4):
			key = t * 4 + style
			before = _capture_begin()
			_top_style(m, root, arms, elbows, key, style)
			_warp_objects(_capture_meshes(before), prof)
			before = _capture_begin()
			_bottom_style(m, root, leg_scales, hip_root, key, style)
			_warp_objects(_capture_meshes(before), prof)
			before = _capture_begin()
			_shoe_style(m, root, leg_scales, key, style)
			_warp_objects(_capture_meshes(before), prof)

	# 头饰（4 型：头巾 / 宽檐帽 / 废铁盔 / 兜帽）
	scarf = hair_cap("Helm_0_cap", m["trim"], (0.0, 0.004, 1.656),
					 (0.097, 0.113, 0.116), seed=21)
	parent_to(scarf, head)
	parent_to(_belt("Helm_0_band", 1.694, 0.086, 0.102, 0.006, 0.009, m["trim"],
					major_seg=24), head)
	knot = ellipsoid("Helm_0_knot", 1.0, (0.0, -0.108, 1.690), m["trim"],
					 scale=(0.024, 0.020, 0.020), segments=10, rings=6)
	parent_to(knot, head)
	for i, (px, py, pz, ex, ey, ez) in enumerate(((-0.012, -0.112, 1.680, -0.020, -0.128, 1.598),
												  (0.014, -0.110, 1.682, 0.028, -0.122, 1.610))):
		tail = capsule_between("Helm_0_tail_%d" % i, (px, py, pz), (ex, ey, ez),
							   0.012, m["trim"], segments=10, rings=6)
		parent_to(tail, head)
	parent_to(cylinder("Helm_1_brim", 0.190, 0.190, 0.014, (0.0, 0.010, 1.708),
					   m["trim"], segments=28), head)
	parent_to(cylinder("Helm_1_crown", 0.106, 0.088, 0.095, (0.0, 0.006, 1.757),
					   m["trim"], segments=24), head)
	parent_to(_belt("Helm_1_band", 1.724, 0.104, 0.112, 0.006, 0.008, m["upper"],
					major_seg=24), head)
	parent_to(box("Helm_1_buckle", (0.020, 0.012, 0.016), (0.0, 0.120, 1.724),
				  m["metal"], bevel=0.003), head)
	dome = hair_cap("Helm_2_dome", m["metal"], (0.0, 0.004, 1.660),
					(0.104, 0.118, 0.122), seed=23)
	parent_to(dome, head)
	parent_to(_belt("Helm_2_rim", 1.736, 0.098, 0.114, 0.006, 0.010, m["trim"],
					major_seg=24), head)
	for i, ang in enumerate((0.35, 1.2, 2.4, 3.5, 4.6, 5.5)):
		px = math.cos(ang) * 0.094
		py = math.sin(ang) * 0.106 + 0.006
		rivet = ellipsoid("Helm_2_rivet_%d" % i, 0.008, (px, py, 1.734), m["metal"],
						  segments=8, rings=5)
		parent_to(rivet, head)
	parent_to(box("Helm_2_nose", (0.020, 0.012, 0.052), (0.0, 0.116, 1.678),
				  m["metal"], bevel=0.003), head)
	hood = hair_cap("Helm_3_cap", m["upper"], (0.0, 0.004, 1.656),
					(0.115, 0.133, 0.135), seed=24)
	parent_to(hood, head)
	for side, sx in (("l", -1.0), ("r", 1.0)):
		side_panel = ellipsoid("Helm_3_side_%s" % side, 1.0, (sx * 0.086, 0.024, 1.634),
							   m["upper"], scale=(0.030, 0.078, 0.096),
							   segments=14, rings=8)
		parent_to(side_panel, head)
	parent_to(_band("Helm_3_cowl", [(1.600, 0.126, 0.118, -0.008),
									(1.520, 0.146, 0.132, -0.018),
									(1.440, 0.168, 0.148, -0.030)],
					m["upper"], segments=26, jag=0.022, thickness=0.008, seed=25), head)
	rim = torus("Helm_3_rim", 0.112, 0.013, (0.0, 0.036, 1.662), m["trim"],
				rot=(math.radians(90.0), 0.0, 0.0), major_seg=24, minor_seg=6)
	parent_to(rim, head)

	return root



BUILDERS = {
	"deer": build_deer,
	"axe_stone": build_axe_stone,
	"player": build_player,
}
for _n, _c in QUAD_RECIPES.items():
	BUILDERS[_n] = (lambda n=_n, c=_c: build_quadruped(c, n))
for _n, _c in BIRD_RECIPES.items():
	BUILDERS[_n] = (lambda n=_n, c=_c: build_bird(c, n))
for _n, _c in ZOMBIE_VARIANTS.items():
	BUILDERS[_n] = (lambda c=_c: build_zombie_skinned(c))
BUILDERS["bat"] = lambda: build_bat(
	dict(color=(0.22, 0.20, 0.26), body=(0.07, 0.11, 0.09), body_z=0.30, wingspan=0.55), "bat")
BUILDERS["cave_spider"] = lambda: build_spider(
	dict(color=(0.26, 0.24, 0.28), eye=(0.85, 0.15, 0.10)), "cave_spider")
BUILDERS["rock_crab"] = lambda: build_crab(
	dict(color=(0.36, 0.40, 0.44), body_z=0.20), "rock_crab")
BUILDERS["abyss_worm"] = lambda: build_worm(
	dict(color=(0.30, 0.22, 0.36), length=1.30, radius=0.22, arch=0.55), "abyss_worm")
BUILDERS["doom_eye"] = lambda: build_eye_monster(
	dict(color=(0.28, 0.12, 0.40), radius=0.55, body_z=1.05, tentacles=7), "doom_eye")
BUILDERS["desert_scorpion"] = lambda: build_scorpion(
	dict(color=(0.32, 0.26, 0.20)), "desert_scorpion")
for _n, (_f, _c) in BUILDING_RECIPES.items():
	BUILDERS[_n] = (lambda f=_f, c=_c, n=_n: f(c, n))
for _n, (_f, _c) in OBJECT_RECIPES.items():
	BUILDERS[_n] = (lambda f=_f, c=_c, n=_n: f(c, n))
for _n, (_f, _c) in PLANT_RECIPES.items():
	BUILDERS[_n] = (lambda f=_f, c=_c, n=_n: f(c, n))
for _n, (_f, _c) in ITEM_RECIPES.items():
	BUILDERS[_n] = (lambda f=_f, c=_c, n=_n: f(c, n))


def count_triangles() -> int:
	dg = bpy.context.evaluated_depsgraph_get()
	total = 0
	for ob in bpy.context.scene.objects:
		if ob.type != 'MESH':
			continue
		ev = ob.evaluated_get(dg)
		me = ev.to_mesh()
		me.calc_loop_triangles()
		total += len(me.loop_triangles)
		ev.to_mesh_clear()
	return total


def export_glb(path: str) -> None:
	os.makedirs(os.path.dirname(path), exist_ok=True)
	bpy.ops.export_scene.gltf(
		filepath=path,
		export_format='GLB',
		export_apply=True,
		export_yup=True,
		use_selection=False,
		export_animations=True,
		export_animation_mode='ACTIONS',
		export_force_sampling=True,
		export_cameras=False,
		export_lights=False,
	)


CORE_UNITS = "core/assets/models/units"
FARM_UNITS = "mod/ashsoil.farming/assets/models/units"
ZOMBIE_UNITS = "mod/ashsoil.zombie/assets/models/units"
CORE_ITEMS = "core/assets/models/items"
FARM_ITEMS = "mod/ashsoil.farming/assets/models/items"
APOC_ITEMS = "mod/ashsoil.farming.apocalypse/assets/models/items"
ABILITY_ITEMS = "mod/ashsoil.ability/assets/models/items"
ZOMBIE_ITEMS = "mod/ashsoil.zombie/assets/models/items"
CORE_BUILDINGS = "core/assets/models/buildings"
FARM_BUILDINGS = "mod/ashsoil.farming/assets/models/buildings"
APOC_BUILDINGS = "mod/ashsoil.farming.apocalypse/assets/models/buildings"
ABILITY_BUILDINGS = "mod/ashsoil.ability/assets/models/buildings"
ZOMBIE_BUILDINGS = "mod/ashsoil.zombie/assets/models/buildings"
CORE_OBJECTS = "core/assets/models/objects"

MODEL_HOME = {
	"deer": [CORE_UNITS],
	"player": [CORE_UNITS],
	"axe_stone": [CORE_ITEMS], "axe_wood": [CORE_ITEMS], "sword_wood": [CORE_ITEMS],
	"spear_wood": [CORE_ITEMS], "fiber": [CORE_ITEMS],
	"cow": [FARM_UNITS], "pig": [FARM_UNITS], "sheep": [FARM_UNITS], "chicken": [FARM_UNITS],
	"rabbit": [CORE_UNITS, FARM_UNITS],
	"boar": [CORE_UNITS], "wolf_mutant": [CORE_UNITS], "mutant_lizard": [CORE_UNITS],
	"rat_giant": [CORE_UNITS], "abyss_guardian": [CORE_UNITS], "abyss_worm": [CORE_UNITS],
	"bat": [CORE_UNITS], "bird": [CORE_UNITS], "cave_spider": [CORE_UNITS],
	"rock_crab": [CORE_UNITS], "doom_eye": [CORE_UNITS],
	"zombie_normal": [ZOMBIE_UNITS], "zombie_runner": [ZOMBIE_UNITS],
	"zombie_spitter": [ZOMBIE_UNITS], "zombie_burster": [ZOMBIE_UNITS],
	"zombie_screamer": [ZOMBIE_UNITS], "zombie_armored": [ZOMBIE_UNITS],
	"zombie_fatty": [ZOMBIE_UNITS], "zombie_crawler": [ZOMBIE_UNITS],
	"zombie_player": [ZOMBIE_UNITS], "zombie_alpha": [ZOMBIE_UNITS],
	"zombie_giant": [ZOMBIE_UNITS],
	"campfire": [CORE_BUILDINGS], "chest": [CORE_BUILDINGS], "door": [CORE_BUILDINGS],
	"floor": [CORE_BUILDINGS], "respawn_point": [CORE_BUILDINGS], "stove": [CORE_BUILDINGS],
	"wall": [CORE_BUILDINGS], "workbench": [CORE_BUILDINGS], "fence_wood": [CORE_BUILDINGS],
	"barn": [FARM_BUILDINGS], "chicken_coop": [FARM_BUILDINGS], "fence": [FARM_BUILDINGS],
	"kitchen": [FARM_BUILDINGS], "mill": [FARM_BUILDINGS], "pigsty": [FARM_BUILDINGS],
	"rabbit_hutch": [FARM_BUILDINGS], "scarecrow": [FARM_BUILDINGS],
	"sheep_pen": [FARM_BUILDINGS], "silo": [FARM_BUILDINGS],
	"defense_wall": [APOC_BUILDINGS], "greenhouse": [APOC_BUILDINGS],
	"mood_lamp": [APOC_BUILDINGS], "purification_station": [APOC_BUILDINGS],
	"shelter": [APOC_BUILDINGS],
	"core_lab": [ABILITY_BUILDINGS], "core_storage": [ABILITY_BUILDINGS],
	"energy_altar": [ABILITY_BUILDINGS], "scanner": [ABILITY_BUILDINGS],
	"training_ground": [ABILITY_BUILDINGS],
	"barbed_wire": [ZOMBIE_BUILDINGS], "barricade": [ZOMBIE_BUILDINGS],
	"lab_table": [ZOMBIE_BUILDINGS], "spike_trap": [ZOMBIE_BUILDINGS],
	"turret": [ZOMBIE_BUILDINGS],
	"house": [CORE_BUILDINGS], "market_stall": [CORE_BUILDINGS], "well": [FARM_BUILDINGS, CORE_BUILDINGS],
	"fox": [CORE_UNITS], "desert_scorpion": [CORE_UNITS], "seagull": [CORE_UNITS],
	"cactus": [CORE_OBJECTS], "palm_tree": [CORE_OBJECTS], "pine_tree": [CORE_OBJECTS],
	"ore_copper": [CORE_OBJECTS], "seashell": [CORE_OBJECTS],
	"cactus_flesh": [CORE_ITEMS], "coconut": [CORE_ITEMS], "pine_resin": [CORE_ITEMS],
	"copper_ore": [CORE_ITEMS],
	"tree": [CORE_OBJECTS], "apple_tree": [CORE_OBJECTS], "tree_stump": [CORE_OBJECTS],
	"chopped_log": [CORE_OBJECTS], "stone_large": [CORE_OBJECTS],
	"stone_small": [CORE_OBJECTS], "water_stone_small": [CORE_OBJECTS],
	"raspberry_bush": [CORE_OBJECTS], "fiber_bush": [CORE_OBJECTS],
	"flower_yellow_small": [CORE_OBJECTS],
	"sunflower": [CORE_OBJECTS], "mushroom": [CORE_OBJECTS], "poison_mushroom": [CORE_OBJECTS],
	"blood_vine": [APOC_ITEMS], "crystal_cactus": [APOC_ITEMS], "glow_berry": [APOC_ITEMS],
	"iron_root": [APOC_ITEMS], "mutant_tomato": [APOC_ITEMS], "radiation_flower": [APOC_ITEMS],
	"toxic_mushroom": [APOC_ITEMS], "void_grass": [APOC_ITEMS],
}

CORE_ITEM_STEMS = [
	"iron_ingot", "coal", "iron_ore", "adamantine_ore", "stone", "wood", "torch", "arrow",
	"seed",
	"axe_iron", "axe_adamantite", "pickaxe_stone", "pickaxe_iron", "pickaxe_adamantite",
	"sword_stone", "sword_iron", "sword_adamantite",
	"bow_wood", "bow_iron", "bow_adamantite", "weapon_shield_wood", "weapon_shield_iron",
]
FARM_ITEM_STEMS = [
	"cabbage", "cabbage_seed", "carrot", "carrot_seed", "corn", "corn_seed",
	"potato", "potato_seed", "baked_potato", "pumpkin", "pumpkin_seed", "tomato", "tomato_seed",
	"wheat", "wheat_seed", "rice", "rice_seed", "rice_grain", "rice_ball",
	"egg", "milk", "bread", "corn_bread", "fried_egg", "flour",
	"basic_fertilizer", "advanced_fertilizer", "bone_meal",
	"raw_beef", "raw_pork", "raw_mutton", "raw_chicken", "raw_rabbit", "roasted_meat",
	"fish_bass", "fish_carp", "fish_catfish", "fish_golden", "fish_salmon",
	"carrot_soup", "pumpkin_soup", "tomato_soup", "fish_soup", "meat_stew", "vegetable_salad",
	"hoe_wood", "hoe_iron", "sickle", "fishing_rod", "bucket", "watering_can",
	"leather", "rabbit_fur", "wool",
]
APOC_ITEM_STEMS = [
	"blood_vine_fruit", "blood_vine_seed", "crystal_cactus_seed", "glow_berry_seed",
	"iron_root_seed", "mutant_tomato_seed", "radiation_flower_seed", "void_grass_seed",
	"mutant_tomato", "iron_root", "mutant_egg", "mutant_milk", "mutant_beef",
	"mutant_chicken_meat", "mutant_rabbit_meat", "mutant_feast",
	"apocalypse_stew", "blood_soup", "purified_water", "radiation_tea", "glow_omelette",
	"night_vision_potion", "toxic_arrow", "toxic_bow", "crystal_sword", "crystal_spike",
	"radiation_petal", "toxic_gel", "anti_radiation_pill", "chitin", "chitin_armor",
	"mutant_fertilizer", "void_fiber", "toxic_mushroom_spore", "leather", "rabbit_fur",
]
ABILITY_ITEM_STEMS = [
	"core_fragment", "awakening_booster", "affinity_reset", "skill_reroll",
	"energy_potion", "greater_energy_potion",
] + ["%s_%d" % (elem, tier) for elem in ELEMENT_COLORS for tier in range(6)]
ZOMBIE_ITEM_STEMS = [
	"bone", "bone_arrow", "bullet", "rifle_ammo", "gunpowder", "serum", "full_cure",
	"anti_infection_pill", "rotten_flesh", "shell", "venom_gland",
	"zombie_core", "zombie_essence", "bone_meal",
	"gun_pistol", "gun_rifle", "gun_shotgun", "gun_smg",
	"melee_bat", "melee_machete", "melee_chainsaw",
]
for _n in CORE_ITEM_STEMS:
	MODEL_HOME[_n] = [CORE_ITEMS]
for _n in FARM_ITEM_STEMS:
	MODEL_HOME[_n] = [FARM_ITEMS]
for _n in APOC_ITEM_STEMS:
	MODEL_HOME[_n] = [APOC_ITEMS]
for _n in ABILITY_ITEM_STEMS:
	MODEL_HOME[_n] = [ABILITY_ITEMS]
for _n in ZOMBIE_ITEM_STEMS:
	MODEL_HOME[_n] = [ZOMBIE_ITEMS]
MODEL_HOME["leather"] = [FARM_ITEMS, APOC_ITEMS]
MODEL_HOME["rabbit_fur"] = [FARM_ITEMS, APOC_ITEMS]
MODEL_HOME["bone_meal"] = [FARM_ITEMS, ZOMBIE_ITEMS]

# 图标输出：模型名 -> 相对项目根的 PNG 目录（assets/textures 下按类别分组）
ICON_HOME = {
	"axe_wood": "core/assets/textures/items",
	"sword_wood": "core/assets/textures/items",
	"spear_wood": "core/assets/textures/items",
	"wood": "core/assets/textures/items",
	"fiber": "core/assets/textures/items",
	"fence_wood": "core/assets/textures/buildings",
	"fiber_bush": "core/assets/textures/objects",
	"house": "core/assets/textures/buildings",
	"market_stall": "core/assets/textures/buildings",
	"well": "core/assets/textures/buildings",
	"cactus": "core/assets/textures/objects",
	"palm_tree": "core/assets/textures/objects",
	"pine_tree": "core/assets/textures/objects",
	"ore_copper": "core/assets/textures/objects",
	"seashell": "core/assets/textures/objects",
	"fox": "core/assets/textures/units",
	"desert_scorpion": "core/assets/textures/units",
	"seagull": "core/assets/textures/units",
	"cactus_flesh": "core/assets/textures/items",
	"coconut": "core/assets/textures/items",
	"pine_resin": "core/assets/textures/items",
	"copper_ore": "core/assets/textures/items",
}
# 图标画面内滚转角度（细长武器斜放更易辨识）
ICON_ROLL = {
	"spear_wood": 34.0,
}


def render_icon(path, roll_deg=0.0):
	"""把当前场景渲染为透明底方形图标：正交 3/4 视角 + 三点面光。"""
	lo = Vector((1e9, 1e9, 1e9))
	hi = Vector((-1e9, -1e9, -1e9))
	found = False
	for ob in bpy.context.scene.objects:
		if ob.type != 'MESH':
			continue
		for corner in ob.bound_box:
			p = ob.matrix_world @ Vector(corner)
			lo.x, lo.y, lo.z = min(lo.x, p.x), min(lo.y, p.y), min(lo.z, p.z)
			hi.x, hi.y, hi.z = max(hi.x, p.x), max(hi.y, p.y), max(hi.z, p.z)
			found = True
	if not found:
		return False
	size = hi - lo
	center = (lo + hi) * 0.5
	extent = max(size.x, size.y, size.z, 0.2)
	scene = bpy.context.scene
	cam_data = bpy.data.cameras.new("IconCam")
	cam_data.type = 'ORTHO'
	cam_data.ortho_scale = extent * 1.22
	cam = bpy.data.objects.new("IconCam", cam_data)
	scene.collection.objects.link(cam)
	direction = Vector((0.78, 0.95, 0.62)).normalized()
	cam.location = center + direction * (extent * 3.0)
	cam.rotation_mode = 'QUATERNION'
	cam.rotation_quaternion = (center - cam.location).to_track_quat('-Z', 'Y')
	if roll_deg != 0.0:
		cam.rotation_quaternion = cam.rotation_quaternion @ Quaternion(
			(0.0, 0.0, 1.0), math.radians(roll_deg))
	scene.camera = cam

	def add_light(light_name, offset, energy, size_mul):
		data = bpy.data.lights.new(light_name, 'AREA')
		data.energy = energy
		data.size = max(extent * size_mul, 0.15)
		ob = bpy.data.objects.new(light_name, data)
		scene.collection.objects.link(ob)
		ob.location = center + Vector(offset) * extent
		ob.rotation_mode = 'QUATERNION'
		ob.rotation_quaternion = (center - ob.location).to_track_quat('-Z', 'Y')
		return ob

	base = max(extent, 0.5)
	add_light("IconKey", (1.6, 1.9, 2.4), 260.0 * base * base, 1.5)
	add_light("IconFill", (-2.0, 1.2, 1.0), 90.0 * base * base, 2.0)
	add_light("IconRim", (-0.4, -2.2, 1.8), 150.0 * base * base, 1.6)
	world = bpy.data.worlds.new("IconWorld")
	world.use_nodes = True
	bg = world.node_tree.nodes.get("Background")
	if bg is not None:
		bg.inputs[0].default_value = (0.06, 0.065, 0.07, 1.0)
		bg.inputs[1].default_value = 0.6
	scene.world = world
	scene.render.engine = 'CYCLES'
	scene.cycles.device = 'CPU'
	scene.cycles.samples = 32
	try:
		scene.cycles.use_denoising = True
	except Exception:
		pass
	scene.render.resolution_x = 512
	scene.render.resolution_y = 512
	scene.render.resolution_percentage = 100
	scene.render.film_transparent = True
	scene.render.image_settings.file_format = 'PNG'
	scene.render.image_settings.color_mode = 'RGBA'
	scene.view_settings.view_transform = 'Standard'
	try:
		scene.view_settings.look = 'None'
	except Exception:
		pass
	scene.view_settings.exposure = 0.0
	scene.render.filepath = path
	os.makedirs(os.path.dirname(path), exist_ok=True)
	bpy.ops.render.render(write_still=True)
	return os.path.isfile(path)


def main() -> None:
	argv = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
	parser = argparse.ArgumentParser()
	parser.add_argument("--names", default="all", help="逗号分隔的模型名，或 all")
	parser.add_argument("--out", default="", help="输出 GLB 目录（单目录模式）")
	parser.add_argument("--batch-root", default="", help="项目根目录：按 MODEL_HOME 自动写入各命名空间 assets")
	parser.add_argument("--icons", action="store_true", help="同时渲染 ICON_HOME 中的透明底 PNG 图标")
	args = parser.parse_args(argv)

	names = list(BUILDERS.keys()) if args.names == "all" else [n.strip() for n in args.names.split(",") if n.strip()]
	for name in names:
		if name not in BUILDERS:
			print("[build_models] 跳过未知模型: %s" % name)
			continue
		homes = MODEL_HOME.get(name, [])
		if args.batch_root and not homes:
			print("[build_models] 缺少输出映射，跳过: %s" % name)
			continue
		reset_scene()
		bpy.context.view_layer.update()
		BUILDERS[name]()
		bpy.context.view_layer.update()
		uv_unwrap_all()
		bpy.context.view_layer.update()
		tris = count_triangles()
		if args.batch_root:
			out_dirs = [os.path.join(args.batch_root, h) for h in homes]
		else:
			out_dirs = [args.out]
		for out_dir in out_dirs:
			out_path = os.path.join(out_dir, name + ".glb")
			export_glb(out_path)
			size_kb = os.path.getsize(out_path) / 1024.0
			print("[build_models] %-18s tris=%6d  size=%7.1fKB -> %s" % (name, tris, size_kb, out_path))
		if args.icons and args.batch_root and name in ICON_HOME:
			icon_path = os.path.join(args.batch_root, ICON_HOME[name], name + ".png")
			if render_icon(icon_path, ICON_ROLL.get(name, 0.0)):
				print("[build_models] icon -> %s" % icon_path)


if __name__ == "__main__":
	main()
