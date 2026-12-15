"""手枪工作室预览：正确按宽高比取景的真实 Blender EEVEE 渲染（只读 GLB，不进游戏）。

用法：
    blender.exe --background --python tools/blender/pistol_review.py -- <glb> <输出前缀> [views]
    views 省略 = hero,side,front,rear,left；可传逗号分隔的 hero,side,front,rear,left。
输出 <前缀>_<view>.png。只显示 Base + Mag_standard，变体不叠加。
灯光是跟随镜头布置的三盏区域灯 + 冷灰环境，用于检查形体、倒角、分层和材质反差；
它不是 Godot 实机画面：运行时 weapon_glb.gd 会按材质名重建 StandardMaterial3D。
"""

import math
import os
import sys

import bpy
from mathutils import Vector

VIEWS = {
    "hero": (1.0, -0.28, 0.16),
    "side": (1.0, 0.0, 0.035),
    "front": (1.0, 0.72, 0.28),
    "rear": (1.0, -0.86, 0.32),
    "left": (-1.0, 0.48, 0.24),
}

def parse_args():
    argv = sys.argv
    args = argv[argv.index("--") + 1:] if "--" in argv else []
    if len(args) < 2:
        print("USAGE: -- <glb> <out_prefix> [views]")
        sys.exit(1)
    views = args[2].split(",") if len(args) > 2 else ["hero", "side", "front", "rear", "left"]
    for v in views:
        if v not in VIEWS:
            print("UNKNOWN view=%s, choose from %s" % (v, ",".join(VIEWS)))
            sys.exit(1)
    return args[0], args[1], views

def bbox_of(objs):
    pts = [o.matrix_world @ Vector(c) for o in objs for c in o.bound_box]
    lo = Vector((min(p.x for p in pts), min(p.y for p in pts), min(p.z for p in pts)))
    hi = Vector((max(p.x for p in pts), max(p.y for p in pts), max(p.z for p in pts)))
    return lo, hi, pts

def aim_camera(cam, center, direction, pts, aspect, margin=1.10):
    d = Vector(direction).normalized()
    quat = (-d).to_track_quat("-Z", "Y")
    cam.data.sensor_fit = "HORIZONTAL"
    right = quat @ Vector((1.0, 0.0, 0.0))
    up = quat @ Vector((0.0, 1.0, 0.0))
    hw = max(abs((p - center).dot(right)) for p in pts)
    hh = max(abs((p - center).dot(up)) for p in pts)
    tan_h = math.tan(cam.data.angle * 0.5)
    tan_v = tan_h / aspect
    dist = max(hw / tan_h, hh / tan_v) * margin
    cam.location = center + d * dist
    cam.rotation_euler = quat.to_euler()
    return right, up, d, dist

def place_area(name, center, pos, target, size, power, color, scene):
    data = bpy.data.lights.new(name, "AREA")
    data.shape = "RECTANGLE"
    data.size = size
    data.size_y = size * 0.64
    data.energy = power
    data.color = color
    ob = bpy.data.objects.new(name, data)
    scene.collection.objects.link(ob)
    ob.location = pos
    ob.rotation_euler = (Vector(target) - Vector(pos)).to_track_quat("-Z", "Y").to_euler()
    return ob

def main():
    glb, prefix, views = parse_args()
    bpy.ops.wm.read_factory_settings(use_empty=True)
    bpy.ops.import_scene.gltf(filepath=glb)
    meshes = [o for o in bpy.context.scene.objects if o.type == "MESH"]
    keep = ("Base", "Mag_standard")
    shown = []
    for o in meshes:
        if any(o.name == k or o.name.startswith(k + ".") for k in keep):
            shown.append(o)
        else:
            o.hide_render = True
            o.hide_viewport = True
    if not shown:
        print("PISTOL_PREVIEW no visible mesh")
        sys.exit(1)
    lo, hi, pts = bbox_of(shown)
    center = (lo + hi) * 0.5
    radius = (hi - lo).length * 0.5
    print("PISTOL_PREVIEW %s meshes=%s size=(%.3f, %.3f, %.3f)" % (
        os.path.basename(glb), ",".join(o.name for o in shown), hi.x - lo.x, hi.y - lo.y, hi.z - lo.z))

    scene = bpy.context.scene
    for engine in ("BLENDER_EEVEE_NEXT", "BLENDER_EEVEE", "BLENDER_WORKBENCH"):
        try:
            scene.render.engine = engine
            break
        except TypeError:
            continue
    if hasattr(scene, "eevee"):
        try:
            scene.eevee.taa_render_samples = 64
        except Exception:
            pass
        for attr, val in (("use_raytracing", True), ("use_shadows", True), ("use_gtao", True)):
            if hasattr(scene.eevee, attr):
                try:
                    setattr(scene.eevee, attr, val)
                except Exception:
                    pass
    W, H = 1600, 1000
    aspect = W / H
    scene.render.resolution_x = W
    scene.render.resolution_y = H
    scene.render.resolution_percentage = 100
    scene.render.image_settings.file_format = "PNG"
    scene.render.image_settings.color_mode = "RGB"
    scene.render.film_transparent = False
    try:
        scene.view_settings.view_transform = "AgX"
    except Exception:
        pass
    for look in ("AgX - Medium High Contrast", "AgX - Medium High Contrast", "Medium High Contrast"):
        try:
            scene.view_settings.look = look
            break
        except Exception:
            continue

    world = bpy.data.worlds.new("studio_world")
    world.use_nodes = True
    bg = world.node_tree.nodes.get("Background")
    if bg is not None:
        bg.inputs[0].default_value = (0.085, 0.10, 0.135, 1.0)
        bg.inputs[1].default_value = 0.42
    scene.world = world

    cam_data = bpy.data.cameras.new("pistol_cam")
    cam_data.angle = math.radians(29.0)
    cam_data.clip_start = 0.005
    cam_data.clip_end = 50.0
    cam = bpy.data.objects.new("pistol_cam", cam_data)
    scene.collection.objects.link(cam)
    scene.camera = cam

    # 灯光每帧按画面右/上方向摆放：主光在右上方偏暖，冷色轮廓光从左后上擦边，
    # 大面积低强度补光在左前下方。尺寸/距离按模型半径缩放，五把手枪曝光一致。
    D = radius * 4.0
    key = place_area("key", center, center, center, radius * 3.2, radius * radius * 300.0, (1.0, 0.92, 0.84), scene)
    rim = place_area("rim", center, center, center, radius * 2.1, radius * radius * 450.0, (0.68, 0.82, 1.0), scene)
    fill = place_area("fill", center, center, center, radius * 5.0, radius * radius * 85.0, (0.78, 0.88, 1.0), scene)
    strip = place_area("strip", center, center, center, radius * 4.2, radius * radius * 105.0, (0.95, 0.97, 1.0), scene)

    for tag in views:
        right, up, toward, dist = aim_camera(cam, center, VIEWS[tag], pts, aspect)
        key.location = center + toward * D * 0.72 + right * D * 0.85 + up * D * 0.95
        key.rotation_euler = (center - key.location).to_track_quat("-Z", "Y").to_euler()
        rim.location = center - toward * D * 0.55 - right * D * 0.95 + up * D * 0.85
        rim.rotation_euler = (center - rim.location).to_track_quat("-Z", "Y").to_euler()
        fill.location = center + toward * D * 0.82 - right * D * 0.90 + up * D * 0.10
        fill.rotation_euler = (center - fill.location).to_track_quat("-Z", "Y").to_euler()
        strip.location = center + toward * D * 0.60 + right * D * 0.15 - up * D * 0.95
        strip.rotation_euler = (center - strip.location).to_track_quat("-Z", "Y").to_euler()
        strip.data.size = dist * 1.25
        strip.data.size_y = dist * 0.18
        scene.render.filepath = "%s_%s.png" % (prefix, tag)
        bpy.ops.render.render(write_still=True)
        print("PISTOL_PREVIEW saved %s" % scene.render.filepath)

main()
