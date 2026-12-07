"""把一个枪械 GLB 渲染成预览图（建模自查用，不进游戏）。

用法：
    blender.exe --background --python tools/blender/preview.py -- <glb> <输出前缀> [保留的节点名,逗号分隔]

只显示 Base + 指定的配件节点（默认原厂件：Mag_standard / Stock_standard /
Muzzle_none / Grip_none），其余变体隐藏 —— 二十几个变体叠在一起看不出问题。
输出 <前缀>_side.png / _quarter.png / _rear.png。

坐标：glTF 导入后 Blender 里是 Z 朝上、枪口朝 +Y、枪右侧朝 +X。
"""

import math
import os
import sys

import bpy
from mathutils import Vector

DEFAULT_KEEP = ("Base", "Mag_standard", "Stock_standard", "Muzzle_none", "Grip_none")


def parse_args():
    argv = sys.argv
    args = argv[argv.index("--") + 1:] if "--" in argv else []
    if len(args) < 2:
        print("USAGE: -- <glb> <out_prefix> [keep,comma]")
        sys.exit(1)
    keep = tuple(args[2].split(",")) if len(args) > 2 else DEFAULT_KEEP
    return args[0], args[1], keep


def bbox_of(objs):
    lo = Vector((1e9, 1e9, 1e9))
    hi = Vector((-1e9, -1e9, -1e9))
    for o in objs:
        for corner in o.bound_box:
            p = o.matrix_world @ Vector(corner)
            lo = Vector((min(lo.x, p.x), min(lo.y, p.y), min(lo.z, p.z)))
            hi = Vector((max(hi.x, p.x), max(hi.y, p.y), max(hi.z, p.z)))
    return lo, hi


def aim(cam, center, direction, radius):
    d = Vector(direction).normalized()
    # cam.data.angle 本身就是弧度，别再转一次。
    cam.location = center + d * (radius / math.tan(cam.data.angle * 0.5) * 1.12)
    look = center - cam.location
    cam.rotation_euler = look.to_track_quat("-Z", "Y").to_euler()


def main():
    glb, prefix, keep = parse_args()
    bpy.ops.wm.read_factory_settings(use_empty=True)
    bpy.ops.import_scene.gltf(filepath=glb)

    meshes = [o for o in bpy.context.scene.objects if o.type == "MESH"]
    shown = []
    for o in meshes:
        nm = o.name
        if any(nm == k or nm.startswith(k + ".") for k in keep):
            shown.append(o)
        else:
            o.hide_render = True
            o.hide_viewport = True
    if not shown:
        print("PREVIEW 没有任何可见网格（keep=%s）" % (keep,))
        sys.exit(1)

    lo, hi = bbox_of(shown)
    center = (lo + hi) * 0.5
    radius = (hi - lo).length * 0.5
    print("PREVIEW %s 可见网格=%d 尺寸 x=%.3f y=%.3f z=%.3f" % (
        os.path.basename(glb), len(shown), hi.x - lo.x, hi.y - lo.y, hi.z - lo.z))

    scene = bpy.context.scene
    for engine in ("BLENDER_EEVEE", "BLENDER_EEVEE_NEXT", "BLENDER_WORKBENCH"):
        try:
            scene.render.engine = engine
            break
        except TypeError:
            continue
    print("PREVIEW engine=%s" % scene.render.engine)
    scene.render.resolution_x = 1600
    scene.render.resolution_y = 800
    scene.render.image_settings.file_format = "PNG"

    world = bpy.data.worlds.new("w")
    world.use_nodes = True
    bg = world.node_tree.nodes.get("Background")
    if bg is not None:
        bg.inputs[0].default_value = (0.30, 0.31, 0.33, 1.0)
        bg.inputs[1].default_value = 1.0
    scene.world = world

    sun = bpy.data.lights.new("sun", "SUN")
    sun.energy = 3.0
    sun_obj = bpy.data.objects.new("sun", sun)
    sun_obj.rotation_euler = (math.radians(48), 0.0, math.radians(-60))
    scene.collection.objects.link(sun_obj)
    fill = bpy.data.lights.new("fill", "SUN")
    fill.energy = 1.2
    fill_obj = bpy.data.objects.new("fill", fill)
    fill_obj.rotation_euler = (math.radians(75), 0.0, math.radians(120))
    scene.collection.objects.link(fill_obj)

    cam_data = bpy.data.cameras.new("cam")
    cam_data.angle = math.radians(32.0)
    cam = bpy.data.objects.new("cam", cam_data)
    scene.collection.objects.link(cam)
    scene.camera = cam

    for tag, direction in (("side", (1.0, 0.0, 0.0)),
                           ("quarter", (0.8, 0.8, 0.35)),
                           ("rear", (0.6, -0.9, 0.45))):
        aim(cam, center, direction, radius)
        scene.render.filepath = "%s_%s.png" % (prefix, tag)
        bpy.ops.render.render(write_still=True)
        print("PREVIEW saved %s" % scene.render.filepath)


main()
