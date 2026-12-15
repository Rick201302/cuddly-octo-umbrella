r"""基地房间审阅渲染脚本：用 Blender 后台加载 GLB，按 dev/base_room_shot.gd 的同机位出图。

只读 GLB、只写 --out 目录（建议放系统 TEMP），不修改模型，不参与游戏运行时。
用法：
    blender --background --python tools/blender/base_review.py -- \
        --glb assets/maps/models/base_room.glb \
        --out %TEMP%/ts_base_review/after --tag after --views all --res 960x540 --samples 40

灯光按 scripts/game/base_room.gd 的 Environment + OmniLight 位置近似（Cycles 无 Godot 单位，
只做前后一致的可读性对比，不代表运行时画质验收）。
"""
import argparse
import math
import os
import sys
import time

import bpy
from mathutils import Vector


def g2b(v):
    return (v[0], -v[2], v[1])


# 与 dev/base_room_shot.gd 相同的九个机位 + 四个局部细节机位（观察者眼睛高度）。
VIEWS = [
    ("a_spawn", (0.0, 1.60, 3.40), (0.0, 1.30, -1.60), 62.0),
    ("b_corner", (4.60, 2.10, 3.70), (-1.60, 1.05, -1.80), 62.0),
    ("c_left", (-4.90, 1.70, 1.80), (0.40, 1.00, -2.00), 62.0),
    ("d_desk", (0.0, 1.38, 0.20), (0.0, 1.36, -1.66), 62.0),
    ("e_medical", (2.60, 1.70, -0.40), (5.70, 1.10, -2.60), 62.0),
    ("f_door", (-1.40, 1.80, -2.40), (3.20, 1.10, 4.47), 62.0),
    ("g_leftwall", (-1.20, 1.70, 0.60), (-5.90, 1.70, 3.30), 62.0),
    ("h_behind", (0.10, 1.62, -3.30), (0.0, 1.40, -1.70), 62.0),
    ("i_seated", (0.0, 1.44, -0.50), (0.0, 1.44, -1.66), 62.0),
    ("j_workbench", (0.55, 1.70, 2.35), (-1.45, 1.15, 4.20), 58.0),
    ("k_armory", (-2.75, 1.62, -2.45), (-5.85, 1.35, -2.60), 45.0),
    ("l_coffee", (2.15, 1.65, -1.40), (4.35, 1.25, -4.20), 58.0),
    ("m_ceiling", (3.20, 1.35, 2.80), (-0.60, 2.85, -1.00), 66.0),
]
CORE_VIEWS = [v[0] for v in VIEWS[:9]]
DETAIL_VIEWS = [v[0] for v in VIEWS[9:]]


def parse_args():
    argv = sys.argv
    argv = argv[argv.index("--") + 1:] if "--" in argv else []
    ap = argparse.ArgumentParser(description="Render TacticalStrike base room review views in Blender")
    ap.add_argument("--glb", required=True)
    ap.add_argument("--out", required=True)
    ap.add_argument("--tag", default="view")
    ap.add_argument("--views", default="core", help="core | detail | all | comma separated names")
    ap.add_argument("--res", default="960x540")
    ap.add_argument("--samples", type=int, default=40)
    ap.add_argument("--screen-emulation", action="store_true",
                    help="加一块运行时终端屏幕的占位发光面，仅审阅用")
    return ap.parse_args(argv)


def setup_world():
    world = bpy.data.worlds.new("BaseReviewWorld")
    bpy.context.scene.world = world
    world.use_nodes = True
    nt = world.node_tree
    nt.nodes.clear()
    out = nt.nodes.new("ShaderNodeOutputWorld")
    bg = nt.nodes.new("ShaderNodeBackground")
    bg.inputs["Strength"].default_value = 1.0
    lp = nt.nodes.new("ShaderNodeLightPath")
    mix = nt.nodes.new("ShaderNodeMixRGB")
    # 非摄像机射线：近似 Godot 的 ambient_light_color * energy；摄像机射线：深蓝灰背景。
    mix.inputs[1].default_value = (0.22, 0.24, 0.28, 1.0)
    mix.inputs[2].default_value = (0.062, 0.068, 0.080, 1.0)
    nt.links.new(lp.outputs["Is Camera Ray"], mix.inputs[0])
    nt.links.new(mix.outputs[0], bg.inputs["Color"])
    nt.links.new(bg.outputs[0], out.inputs["Surface"])


def add_omni(name, pos, power, color):
    data = bpy.data.lights.new(name, "POINT")
    data.energy = power
    data.color = color
    data.shadow_soft_size = 0.12
    ob = bpy.data.objects.new(name, data)
    bpy.context.scene.collection.objects.link(ob)
    ob.location = g2b(pos)
    return ob


def setup_lights():
    # 数值为 Cycles 功率，用同一组参数渲染 before/after，保证对比公平。
    add_omni("L_main", (0.0, 2.85, 0.4), 110.0, (1.0, 0.94, 0.84))
    add_omni("L_monitor_fill", (0.0, 1.35, -1.0), 22.0, (0.70, 0.82, 0.95))
    add_omni("L_rim", (-2.7, 0.35, 2.025), 22.0, (0.85, 0.80, 0.72))
    add_omni("L_armory", (-3.2, 2.85, -1.4), 88.0, (1.0, 0.95, 0.86))
    for i, fz in enumerate((-1.4, 1.6, 3.4)):
        add_omni("L_tube_%d" % i, (0.0, 2.58, fz), 105.0, (0.92, 0.96, 1.0))


def add_screen_emulation():
    # 运行时 base_room.gd 会在 (0, 1.44, -1.681) 放 2.0x1.125 的 SubViewport 屏幕；
    # GLB 自身只有屏幕背板。这里用低强度冷白发光面占位，帮助看清桌区层次。
    import bmesh
    mesh = bpy.data.meshes.new("review_screen")
    bm = bmesh.new()
    w, h = 0.98, 0.56
    y = 1.44
    z = -1.677
    pts = [(-w, y - h, z), (w, y - h, z), (w, y + h, z), (-w, y + h, z)]
    verts = [bm.verts.new(g2b(p)) for p in pts]
    bm.faces.new(verts)
    bm.to_mesh(mesh)
    bm.free()
    ob = bpy.data.objects.new("review_screen", mesh)
    bpy.context.scene.collection.objects.link(ob)
    m = bpy.data.materials.new("review_screen_emit")
    m.use_nodes = True
    b = m.node_tree.nodes.get("Principled BSDF")
    b.inputs["Base Color"].default_value = (0.015, 0.025, 0.035, 1.0)
    b.inputs["Emission Color"].default_value = (0.16, 0.32, 0.42, 1.0)
    b.inputs["Emission Strength"].default_value = 1.5
    mesh.materials.append(m)


def setup_render(res_x, res_y, samples):
    sc = bpy.context.scene
    sc.render.engine = "CYCLES"
    sc.cycles.device = "CPU"
    sc.cycles.samples = samples
    sc.cycles.use_adaptive_sampling = True
    sc.cycles.adaptive_threshold = 0.03
    sc.cycles.use_denoising = True
    sc.cycles.max_bounces = 5
    sc.cycles.diffuse_bounces = 3
    sc.cycles.glossy_bounces = 2
    sc.cycles.transmission_bounces = 3
    sc.cycles.transparent_max_bounces = 4
    sc.cycles.caustics_reflective = False
    sc.cycles.caustics_refractive = False
    sc.render.resolution_x = res_x
    sc.render.resolution_y = res_y
    sc.render.resolution_percentage = 100
    sc.render.image_settings.file_format = "PNG"
    sc.render.image_settings.color_mode = "RGB"
    sc.render.film_transparent = False
    sc.view_settings.view_transform = "AgX"
    try:
        sc.view_settings.look = "AgX - Medium High Contrast"
    except Exception:
        pass
    sc.view_settings.exposure = 0.15
    sc.render.threads_mode = "AUTO"


def setup_camera(view):
    name, pos, target, fov = view
    cam_data = bpy.data.cameras.new("ReviewCam_" + name)
    cam_data.sensor_fit = "VERTICAL"
    cam_data.angle_y = math.radians(fov)
    cam_data.clip_start = 0.03
    cam_data.clip_end = 100.0
    cam = bpy.data.objects.new("ReviewCam_" + name, cam_data)
    bpy.context.scene.collection.objects.link(cam)
    cam.location = g2b(pos)
    direction = Vector(g2b(target)) - Vector(g2b(pos))
    cam.rotation_euler = direction.to_track_quat("-Z", "Y").to_euler()
    return cam


def main():
    args = parse_args()
    res_x, res_y = [int(v) for v in args.res.lower().split("x")]
    out_dir = os.path.abspath(args.out)
    os.makedirs(out_dir, exist_ok=True)

    bpy.ops.wm.read_factory_settings(use_empty=True)
    bpy.ops.import_scene.gltf(filepath=os.path.abspath(args.glb))
    mesh_objs = [o for o in bpy.data.objects if o.type == "MESH"]
    tri_count = sum(max(0, len(o.data.polygons)) for o in mesh_objs)
    print("REVIEW loaded %d mesh objects, %d polygons" % (len(mesh_objs), tri_count))

    setup_world()
    setup_lights()
    if args.screen_emulation:
        add_screen_emulation()
    setup_render(res_x, res_y, args.samples)
    sc = bpy.context.scene

    sel = args.views.strip().lower()
    if sel == "all":
        wanted = None
    elif sel == "core":
        wanted = set(CORE_VIEWS)
    elif sel == "detail":
        wanted = set(DETAIL_VIEWS)
    else:
        wanted = set(v.strip() for v in sel.split(",") if v.strip())
    views = [v for v in VIEWS if wanted is None or v[0] in wanted]
    if not views:
        raise SystemExit("no matching views: %r" % args.views)

    t_all = time.time()
    for view in views:
        name = view[0]
        cam = setup_camera(view)
        sc.camera = cam
        sc.render.filepath = os.path.join(out_dir, "%s__%s.png" % (args.tag, name))
        t = time.time()
        bpy.ops.render.render(write_still=True)
        print("REVIEW rendered %s in %.1fs -> %s" % (name, time.time() - t, sc.render.filepath))
        bpy.data.objects.remove(cam, do_unlink=True)
    print("REVIEW done %d views in %.1fs" % (len(views), time.time() - t_all))


if __name__ == "__main__":
    main()
