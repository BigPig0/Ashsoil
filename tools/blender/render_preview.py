"""Ashsoil 模型预览渲染（Blender 4.5 无头模式）

用法：
  blender -b --factory-startup -P tools/blender/render_preview.py -- \
      --glb <模型.glb> --out <输出.png> [--fit 1.9] [--engine cycles] [--res 720]

说明：
  - 默认 Workbench 引擎（快、看形状与配色），失败可切 cycles（CPU）
  - 相机固定在模型正面右上方 3/4 位置（导入后正面为 +Y）
  - --fit 指定取景尺寸（米），新旧模型对同一模型用相同 fit 可保证比例一致
"""

import argparse
import math
import os
import sys

import bpy
from mathutils import Vector


def reset_scene():
	bpy.ops.wm.read_factory_settings(use_empty=True)


def import_glb(path):
	before = set(bpy.context.scene.objects)
	bpy.ops.import_scene.gltf(filepath=path)
	return [ob for ob in bpy.context.scene.objects if ob not in before]


def hook_vertex_colors(objects):
	"""glTF 导入不会把 COLOR_0 接回材质：预览时手动接到 Base Color。"""
	patched = set()
	for ob in objects:
		if ob.type != 'MESH' or not ob.data.color_attributes:
			continue
		layer = ob.data.color_attributes[0].name
		for mat in ob.data.materials:
			if mat is None or mat.name in patched or mat.node_tree is None:
				continue
			nt = mat.node_tree
			bsdf = nt.nodes.get("Principled BSDF")
			if bsdf is None:
				continue
			linked = False
			for link in nt.links:
				if link.to_socket == bsdf.inputs["Base Color"]:
					linked = True
					break
			if not linked:
				node = nt.nodes.new("ShaderNodeVertexColor")
				node.layer_name = layer
				nt.links.new(node.outputs["Color"], bsdf.inputs["Base Color"])
			patched.add(mat.name)


def world_bounds(objects):
	lo = Vector((1e9, 1e9, 1e9))
	hi = Vector((-1e9, -1e9, -1e9))
	found = False
	for ob in objects:
		if ob.type != 'MESH':
			continue
		if ob.name.startswith("Icosphere"):
			continue  # glTF 导入器生成的骨骼显示用球体，不属于模型
		for corner in ob.bound_box:
			p = ob.matrix_world @ Vector(corner)
			lo.x, lo.y, lo.z = min(lo.x, p.x), min(lo.y, p.y), min(lo.z, p.z)
			hi.x, hi.y, hi.z = max(hi.x, p.x), max(hi.y, p.y), max(hi.z, p.z)
			found = True
	if not found:
		return Vector((-0.5, -0.5, 0)), Vector((0.5, 0.5, 1.0))
	return lo, hi


def add_ground(size, z=0.0):
	mesh = bpy.data.meshes.new("Ground")
	s = size * 0.5
	mesh.from_pydata([(-s, -s, z), (s, -s, z), (s, s, z), (-s, s, z)], [], [(0, 1, 2, 3)])
	mat = bpy.data.materials.new("GroundMat")
	mat.use_nodes = True
	bsdf = mat.node_tree.nodes.get("Principled BSDF")
	bsdf.inputs["Base Color"].default_value = (0.20, 0.21, 0.22, 1.0)
	bsdf.inputs["Roughness"].default_value = 1.0
	mesh.materials.append(mat)
	ob = bpy.data.objects.new("Ground", mesh)
	bpy.context.scene.collection.objects.link(ob)
	return ob


def setup_camera(center, fit):
	cam_data = bpy.data.cameras.new("Cam")
	cam_data.lens = 55.0
	cam = bpy.data.objects.new("Cam", cam_data)
	bpy.context.scene.collection.objects.link(cam)
	direction = Vector((0.85, 1.0, 0.55)).normalized()
	dist = fit * 2.35
	cam.location = center + direction * dist
	cam.rotation_mode = 'QUATERNION'
	cam.rotation_quaternion = (center - cam.location).to_track_quat('-Z', 'Y')
	bpy.context.scene.camera = cam
	return cam


def configure_workbench(scene, res, vcol=False):
	scene.render.engine = 'BLENDER_WORKBENCH'
	scene.render.resolution_x = res
	scene.render.resolution_y = res
	scene.render.resolution_percentage = 100
	scene.render.film_transparent = False
	sh = scene.display.shading
	sh.light = 'STUDIO'
	sh.color_type = 'VERTEX' if vcol else 'MATERIAL'
	sh.show_cavity = True
	sh.cavity_type = 'BOTH'
	sh.curvature_ridge_factor = 1.2
	sh.curvature_valley_factor = 1.0
	sh.show_shadows = True
	sh.shadow_intensity = 0.45
	sh.background_type = 'VIEWPORT'
	sh.background_color = (0.075, 0.08, 0.09)
	scene.display.render_aa = '16'


def configure_cycles(scene, res):
	scene.render.engine = 'CYCLES'
	scene.cycles.device = 'CPU'
	scene.cycles.samples = 24
	scene.render.resolution_x = res
	scene.render.resolution_y = res
	scene.render.film_transparent = False
	scene.view_settings.view_transform = 'Standard'
	scene.view_settings.look = 'None'
	scene.view_settings.exposure = 0.0
	# 三点光
	def add_light(name, kind, loc, energy, size=3.0):
		data = bpy.data.lights.new(name, kind)
		data.energy = energy
		if kind == 'AREA':
			data.size = size
		ob = bpy.data.objects.new(name, data)
		bpy.context.scene.collection.objects.link(ob)
		ob.location = loc
		ob.rotation_mode = 'QUATERNION'
		ob.rotation_quaternion = (Vector((0, 0, 0.8)) - Vector(loc)).to_track_quat('-Z', 'Y')
		return ob

	add_light("Key", 'AREA', (2.5, 3.2, 3.5), 260.0, 4.0)
	add_light("Fill", 'AREA', (-3.0, 2.0, 2.0), 90.0, 5.0)
	add_light("Rim", 'AREA', (0.0, -3.5, 3.0), 130.0, 4.0)
	world = bpy.data.worlds.new("World")
	world.use_nodes = True
	world.node_tree.nodes["Background"].inputs[0].default_value = (0.05, 0.055, 0.06, 1.0)
	world.node_tree.nodes["Background"].inputs[1].default_value = 1.0
	scene.world = world


def main():
	argv = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
	parser = argparse.ArgumentParser()
	parser.add_argument("--glb", required=True)
	parser.add_argument("--out", required=True)
	parser.add_argument("--fit", type=float, default=0.0)
	parser.add_argument("--focus", default="", help="相机注视点 x,y,z（默认模型中心）")
	parser.add_argument("--engine", default="workbench", choices=["workbench", "cycles"])
	parser.add_argument("--anim", default="", help="播放的动画名（glTF action 名）")
	parser.add_argument("--frame", type=int, default=0, help="动画帧")
	parser.add_argument("--res", type=int, default=720)
	parser.add_argument("--vcol", action="store_true", help="Workbench 用顶点色着色（看顶点色材质）")
	args = parser.parse_args(argv)

	reset_scene()
	objects = import_glb(args.glb)
	hook_vertex_colors(objects)
	for ob in objects:
		if ob.type == 'MESH' and ob.name.startswith("Icosphere"):
			ob.hide_render = True
			ob.hide_viewport = True
	if args.anim:
		for ob in objects:
			if ob.type != 'ARMATURE':
				continue
			act = bpy.data.actions.get(args.anim)
			if act is not None:
				ob.animation_data_create()
				for track in ob.animation_data.nla_tracks:
					track.mute = True
				ob.animation_data.action = act
		if args.frame > 0:
			bpy.context.scene.frame_set(args.frame)
	lo, hi = world_bounds(objects)
	size = hi - lo
	print("[render_preview] bounds lo=%s hi=%s size=%s" % (tuple(lo), tuple(hi), tuple(size)))
	fit = args.fit if args.fit > 0.0 else max(size.x, size.y, size.z, 0.4)
	center = (lo + hi) * 0.5
	if args.focus:
		parts = [float(v) for v in args.focus.split(",")]
		if len(parts) == 3:
			center = Vector((parts[0], parts[1], parts[2]))

	add_ground(fit * 8.0, lo.z)
	setup_camera(center, fit)

	scene = bpy.context.scene
	if args.engine == "cycles":
		configure_cycles(scene, args.res)
	else:
		configure_workbench(scene, args.res, args.vcol)
	scene.render.filepath = os.path.abspath(args.out)
	os.makedirs(os.path.dirname(scene.render.filepath), exist_ok=True)
	bpy.ops.render.render(write_still=True)
	print("[render_preview] %s -> %s" % (os.path.basename(args.glb), scene.render.filepath))


if __name__ == "__main__":
	main()
