"""废弃厂房外观套件：Blender 无界面审查渲染（只读 GLB，只写 TEMP）。

用法：
    "D:\software\Blender 5.3\blender.exe" --background --python tools/blender/factory_review.py -- [选项]

选项：
    --tag <name>        输出目录 %TEMP%/tactical_factory_review/<tag>（默认 review）
    --outdir <path>     自定义输出目录，但必须位于系统 TEMP 下，否则拒绝
    --only a,b          只渲染指定构件，如 hall_wall_panel,hall_window
    --skip-components   跳过 12 个单件肖像
    --skip-scenes       跳过拼装场景
    --res 1280x720      拼装场景分辨率（默认 1280x720）

输出：
    components/<id>.png           每件正面偏左 3/4 透视，背面垫墙、地面
    components_sheet_1.png/2.png  如 Pillow 可用则拼 6 张一页；否则省略
    scenes/factory_south_wide.png / _close.png
    scenes/dock_east.png / dock_east_close.png
    scenes/office_south.png
    scenes/guard_booth.png
    index.txt

拼装场景按 scripts/maps/ind04_modules.gd 的落位/缩放口径复现：贴墙件正面 +Z、
原点即安装基准；板件按跨宽缩放、窗按洞宽洞高缩放，门按洞宽缩放。场景里的原墙、
地面与屋顶只是审查用临时块，不导出。渲染不修改任何 GLB 或项目文件。
"""

import math
import os
import sys
import tempfile

import bpy
from mathutils import Vector

ROOT = os.path.abspath(os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", ".."))
MODEL_DIR = os.path.join(ROOT, "assets", "maps", "models", "factory")
KIT = (
    "hall_wall_panel", "hall_window", "hall_roller_door", "hall_roof_unit",
    "hall_pipe_rack", "office_wall_panel", "office_window", "office_door",
    "dock_canopy", "guard_booth", "corner_tower", "factory_sign",
)


def parse_args():
    argv = sys.argv
    args = argv[argv.index("--") + 1:] if "--" in argv else []
    opt = {"tag": "review", "outdir": None, "only": None, "components": True,
           "scenes": True, "res": (1280, 720)}
    i = 0
    while i < len(args):
        a = args[i]
        if a == "--tag":
            opt["tag"] = args[i + 1]; i += 2
        elif a == "--outdir":
            opt["outdir"] = args[i + 1]; i += 2
        elif a == "--only":
            opt["only"] = [s.strip() for s in args[i + 1].split(",") if s.strip()]; i += 2
        elif a == "--skip-components":
            opt["components"] = False; i += 1
        elif a == "--skip-scenes":
            opt["scenes"] = False; i += 1
        elif a == "--res":
            w, h = args[i + 1].lower().split("x"); opt["res"] = (int(w), int(h)); i += 2
        else:
            raise SystemExit("unknown arg: %s" % a)
    return opt


def resolve_outdir(opt):
    base = os.path.realpath(tempfile.gettempdir())
    if opt["outdir"]:
        out = os.path.realpath(os.path.abspath(opt["outdir"]))
    else:
        out = os.path.join(base, "tactical_factory_review", opt["tag"])
    if os.path.commonpath([base.lower(), out.lower()]) != base.lower():
        raise SystemExit("refuse: outdir is not inside TEMP: %s" % out)
    os.makedirs(os.path.join(out, "components"), exist_ok=True)
    os.makedirs(os.path.join(out, "scenes"), exist_ok=True)
    return out


# ---------------------------------------------------------------- 场景/材质/灯光

def reset_scene(samples=24):
    bpy.ops.wm.read_factory_settings(use_empty=True)
    sc = bpy.context.scene
    sc.render.engine = "BLENDER_EEVEE"
    sc.render.image_settings.file_format = "PNG"
    sc.render.film_transparent = False
    sc.render.resolution_percentage = 100
    ee = sc.eevee
    for k, v in (("taa_render_samples", samples), ("use_shadows", True),
                 ("use_raytracing", True), ("use_fast_gi", True)):
        if hasattr(ee, k):
            try:
                setattr(ee, k, v)
            except Exception:
                pass
    try:
        sc.view_settings.view_transform = "AgX"
        sc.view_settings.look = "AgX - Medium High Contrast"
    except Exception:
        pass
    world = bpy.data.worlds.new("review_world")
    world.use_nodes = True
    bg = world.node_tree.nodes.get("Background")
    if bg is not None:
        bg.inputs[0].default_value = (0.30, 0.36, 0.43, 1.0)
        bg.inputs[1].default_value = 0.85
    sc.world = world
    _sun("sun_key", (52.0, 0.0, 35.0), 3.6, (1.0, 0.94, 0.84))
    _sun("sun_fill", (64.0, 0.0, -125.0), 1.1, (0.72, 0.82, 1.0))
    cam_data = bpy.data.cameras.new("review_cam")
    cam_data.lens = 45.0
    cam_data.sensor_width = 36.0
    cam = bpy.data.objects.new("review_cam", cam_data)
    sc.collection.objects.link(cam)
    sc.camera = cam
    return sc, cam


def _sun(name, rot_deg, energy, color):
    data = bpy.data.lights.new(name, "SUN")
    data.energy = energy
    data.color = color
    data.angle = math.radians(2.0)
    ob = bpy.data.objects.new(name, data)
    ob.rotation_euler = tuple(math.radians(v) for v in rot_deg)
    bpy.context.scene.collection.objects.link(ob)
    return ob


def rmat(name, color, rough=0.9, metal=0.0):
    m = bpy.data.materials.get(name)
    if m is None:
        m = bpy.data.materials.new(name)
        m.use_nodes = True
        b = m.node_tree.nodes.get("Principled BSDF")
        b.inputs["Base Color"].default_value = (color[0], color[1], color[2], 1.0)
        b.inputs["Roughness"].default_value = rough
        b.inputs["Metallic"].default_value = metal
    return m


def add_gbox(size, center, mat, name="stage"):
    """Godot 坐标的临时盒体：size=(x,y,z)，center=(x,y,z)，y 朝上。"""
    bpy.ops.mesh.primitive_cube_add(size=1.0, location=(center[0], -center[2], center[1]))
    o = bpy.context.active_object
    o.name = name
    o.scale = (size[0], size[2], size[1])
    o.data.materials.append(mat)
    return o


def add_ground(z=0.0, mat=None, size=300.0):
    mat = mat or rmat("stage_ground", (0.20, 0.205, 0.20), rough=0.95)
    bpy.ops.mesh.primitive_plane_add(size=size, location=(0.0, 0.0, z))
    o = bpy.context.active_object
    o.name = "stage_ground"
    o.data.materials.append(mat)
    return o


# ---------------------------------------------------------------- GLB 导入与落位

def place_model(name, pos=(0.0, 0.0, 0.0), rot_y=0.0, scl=(1.0, 1.0, 1.0)):
    """以 Godot 坐标/旋转/缩放放置 GLB：pos=(x,y,z)，rot_y 绕 +Y，scl=(sx,sy,sz)。"""
    path = os.path.join(MODEL_DIR, name + ".glb")
    if not os.path.isfile(path):
        raise SystemExit("missing GLB: %s" % path)
    before = set(bpy.data.objects)
    bpy.ops.import_scene.gltf(filepath=path)
    new_objs = [o for o in bpy.data.objects if o not in before]
    roots = [o for o in new_objs if o.parent is None]
    empty = bpy.data.objects.new("PLACE_" + name, None)
    bpy.context.scene.collection.objects.link(empty)
    for o in roots:
        o.parent = empty
    # Godot(x,y,z) -> Blender(x,-z,y)；绕 +Y 旋转 = 绕 Blender +Z 同角；缩放交换 y/z 分量。
    empty.location = (pos[0], -pos[2], pos[1])
    empty.rotation_euler = (0.0, 0.0, rot_y)
    empty.scale = (scl[0], scl[2], scl[1])
    bpy.context.view_layer.update()
    return empty, [o for o in new_objs if o.type == "MESH"]


def bbox_of(objs):
    lo = Vector((1e18, 1e18, 1e18))
    hi = Vector((-1e18, -1e18, -1e18))
    found = False
    for o in objs:
        if o.type != "MESH":
            continue
        for c in o.bound_box:
            p = o.matrix_world @ Vector(c)
            found = True
            lo.x = min(lo.x, p.x); lo.y = min(lo.y, p.y); lo.z = min(lo.z, p.z)
            hi.x = max(hi.x, p.x); hi.y = max(hi.y, p.y); hi.z = max(hi.z, p.z)
    return (lo, hi) if found else (Vector((0, 0, 0)), Vector((1, 1, 1)))


def placed_meshes():
    """只取 PLACE_* 空物体下的导入网格，排除审查用地面/原墙等临时块。"""
    out = []
    for o in bpy.data.objects:
        if o.type != "MESH":
            continue
        p = o
        while p is not None:
            if p.name.startswith("PLACE_"):
                out.append(o)
                break
            p = p.parent
    return out


def g2b_dir(v):
    return Vector((v[0], -v[2], v[1]))


def aim_camera(cam, target, direction, radius, lens=45.0, margin=1.10):
    cam.data.lens = lens
    d = Vector(direction).normalized()
    dist = radius / math.tan(cam.data.angle * 0.5) * margin
    cam.location = Vector(target) + d * dist
    cam.rotation_euler = (Vector(target) - cam.location).to_track_quat("-Z", "Y").to_euler()
    cam.location = Vector(target) + d * dist


def render_still(sc, cam, res, path):
    sc.render.resolution_x = res[0]
    sc.render.resolution_y = res[1]
    sc.render.filepath = path
    bpy.context.view_layer.update()
    bpy.ops.render.render(write_still=True)
    print("REVIEW saved %s" % path)


# ---------------------------------------------------------------- 单件肖像

BACKDROP_SKIP = {"guard_booth", "corner_tower", "hall_roof_unit"}


def render_component(name, outdir):
    sc, cam = reset_scene(samples=24)
    empty, meshes = place_model(name)
    lo, hi = bbox_of(meshes)
    center = (lo + hi) * 0.5
    radius = (hi - lo).length * 0.5
    zmin = lo.z
    add_ground(z=zmin)
    if name not in BACKDROP_SKIP:
        bd_mat = rmat("stage_backdrop", (0.33, 0.335, 0.33), rough=0.94)
        bpy.ops.mesh.primitive_plane_add(size=1.0,
            location=(center.x, hi.y + 0.30, center.z + 0.4),
            rotation=(math.radians(90.0), 0.0, 0.0))
        bd = bpy.context.active_object
        bd.name = "stage_backdrop"
        bd.scale = ((hi.x - lo.x) + 3.0, (hi.z - lo.z) + 3.0, 1.0)
        bd.data.materials.append(bd_mat)
    d = (0.62, -1.0, 0.30)
    if name == "hall_roof_unit":
        d = (0.72, -1.0, 0.62)
    elif name == "dock_canopy":
        d = (0.72, -1.0, 0.36)
    elif name in ("guard_booth", "corner_tower"):
        d = (0.72, -1.0, 0.44)
    elif name == "hall_pipe_rack":
        d = (0.55, -1.0, 0.10)
    aim_camera(cam, center, d, radius, lens=50.0, margin=1.08)
    render_still(sc, cam, (640, 480), os.path.join(outdir, "components", name + ".png"))


# ---------------------------------------------------------------- 拼装辅助

def wall_x_with_holes(x0, x1, zc, thick, y0, y1, holes, mat):
    """沿 X 的墙，holes=(xa, xb, ya, yb)，按边界切格。zc 为墙厚中心。"""
    xs = sorted(set([x0, x1] + [h[0] for h in holes] + [h[1] for h in holes]))
    ys = sorted(set([y0, y1] + [h[2] for h in holes] + [h[3] for h in holes]))
    for i in range(len(xs) - 1):
        for j in range(len(ys) - 1):
            a0, a1 = xs[i], xs[i + 1]
            b0, b1 = ys[j], ys[j + 1]
            if a1 - a0 < 1e-4 or b1 - b0 < 1e-4:
                continue
            cx = (a0 + a1) * 0.5; cy = (b0 + b1) * 0.5
            skip = any(h[0] - 1e-4 <= cx <= h[1] + 1e-4 and h[2] - 1e-4 <= cy <= h[3] + 1e-4 for h in holes)
            if not skip:
                add_gbox((a1 - a0, b1 - b0, thick), (cx, cy, zc), mat)


def wall_z_with_holes(z0, z1, xc, thick, y0, y1, holes, mat):
    """沿 Z 的墙，holes=(za, zb, ya, yb)，xc 为墙厚中心。"""
    zs = sorted(set([z0, z1] + [h[0] for h in holes] + [h[1] for h in holes]))
    ys = sorted(set([y0, y1] + [h[2] for h in holes] + [h[3] for h in holes]))
    for i in range(len(zs) - 1):
        for j in range(len(ys) - 1):
            a0, a1 = zs[i], zs[i + 1]
            b0, b1 = ys[j], ys[j + 1]
            if a1 - a0 < 1e-4 or b1 - b0 < 1e-4:
                continue
            cz = (a0 + a1) * 0.5; cy = (b0 + b1) * 0.5
            skip = any(h[0] - 1e-4 <= cz <= h[1] + 1e-4 and h[2] - 1e-4 <= cy <= h[3] + 1e-4 for h in holes)
            if not skip:
                add_gbox((thick, b1 - b0, a1 - a0), (xc, cy, cz), mat)


def facade_run(openings, a0, a1, along_x, wall, rot, base_y, panel_id, panel_size,
               win_id, win_size, bay, gap, target_h, blocks=(), door_id=None, door_w=4.0):
    """复现 ind04_modules.gd::_facade_run 的贴板/窗/门落位。"""
    ops = sorted(openings, key=lambda o: o["a"])
    segs = []
    cursor = a0
    for op in ops:
        oa = max(a0, op["a"]); ob = min(a1, op["b"])
        if ob <= oa:
            continue
        if oa > cursor:
            segs.append((cursor, oa))
        cursor = max(cursor, ob)
    if cursor < a1:
        segs.append((cursor, a1))
    for br in blocks:
        keep = []
        for seg in segs:
            if br[1] <= seg[0] or br[0] >= seg[1]:
                keep.append(seg); continue
            if br[0] > seg[0]:
                keep.append((seg[0], br[0]))
            if br[1] < seg[1]:
                keep.append((br[1], seg[1]))
        segs = keep
    for seg in segs:
        span = seg[1] - seg[0]
        n = max(1, int(round(span / bay)))
        pw = span / float(n)
        if pw < 2.0:
            continue
        for k in range(n):
            along = seg[0] + pw * (k + 0.5)
            if along_x:
                pos = (along, base_y, wall)
            else:
                pos = (wall, base_y, along)
            place_model(panel_id, pos, rot, ((pw - gap) / panel_size[0], target_h / panel_size[1], 1.0))
    for op in ops:
        if op["kind"] != "window":
            continue
        ww = op["b"] - op["a"]
        along = (op["a"] + op["b"]) * 0.5
        pos = (along, base_y + op["sill"], wall) if along_x else (wall, base_y + op["sill"], along)
        place_model(win_id, pos, rot, (ww / win_size[0], op["h"] / win_size[1], 1.0))
    if door_id:
        for op in ops:
            if op["kind"] != "door":
                continue
            dw = op["b"] - op["a"]
            along = (op["a"] + op["b"]) * 0.5
            pos = (along, base_y, wall) if along_x else (wall, base_y, along)
            place_model(door_id, pos, rot, (dw / door_w, 1.0, 1.0))


# ---------------------------------------------------------------- 拼装场景

def render_factory_south(outdir):
    sc, cam = reset_scene(samples=32)
    conc = rmat("stage_concrete", (0.30, 0.295, 0.28), rough=0.95)
    dark = rmat("stage_dark", (0.06, 0.06, 0.06), rough=0.95)
    roofm = rmat("stage_roof", (0.24, 0.24, 0.23), rough=0.9)
    add_ground()
    x0, x1, h = -25.0, 25.0, 7.0
    z_front, z_back = 0.0, -24.0
    # 与 ind04_gen.gd 南墙同口径：门 4.6m @0.20/0.46，窗 3.0/3.2/2.6 @0.32/0.62/0.82（W=50m）
    win_specs = [(0.32, 3.0), (0.62, 3.2), (0.82, 2.6)]
    door_specs = [(0.20, 4.6), (0.46, 4.6)]
    ops = []
    for at, w in door_specs:
        c = x0 + at * (x1 - x0)
        ops.append({"a": c - w * 0.5, "b": c + w * 0.5, "kind": "door"})
    for at, w in win_specs:
        c = x0 + at * (x1 - x0)
        ops.append({"a": c - w * 0.5, "b": c + w * 0.5, "kind": "window", "sill": 1.0, "h": 1.6})
    ops.sort(key=lambda o: o["a"])
    holes = [(o["a"], o["b"], 0.0 if o["kind"] == "door" else o["sill"], 2.6 if o["kind"] == "door" else o["sill"] + o["h"]) for o in ops]
    wall_x_with_holes(x0, x1, -0.15, 0.30, 0.0, h, holes, conc)
    # 背墙/侧墙/地坪/屋面/室内暗盒
    add_gbox((x1 - x0, h, 0.30), (0.0, h * 0.5, z_back), conc)
    add_gbox((0.30, h, z_front - z_back), (x0, h * 0.5, (z_front + z_back) * 0.5), conc)
    add_gbox((0.30, h, z_front - z_back), (x1, h * 0.5, (z_front + z_back) * 0.5), conc)
    add_gbox((x1 - x0 + 0.01, 0.04, -z_back), (0.0, 0.03, z_back * 0.5), dark)
    add_gbox((x1 - x0 + 0.30, 0.30, z_front - z_back + 0.30), (0.0, h + 0.15, (z_front + z_back) * 0.5 - 0.15), roofm)
    # 南立面套件落位
    sign_x = x0 + 0.20 * (x1 - x0)
    facade_run(ops, x0, x1, True, 0.0, 0.0, 0.0, "hall_wall_panel", (5.0, 7.0),
               "hall_window", (3.0, 1.6), 5.0, 0.12, h, blocks=[(sign_x - 3.2, sign_x + 3.2)],
               door_id="hall_roller_door", door_w=4.0)
    place_model("factory_sign", (sign_x, 4.3, 0.0))
    place_model("corner_tower", (x0 - 2.5, 0.0, 2.5))
    place_model("hall_roof_unit", (-14.0, h + 0.22, -5.0), 0.0)
    place_model("hall_roof_unit", (8.0, h + 0.22, -10.0), math.pi * 0.5)
    place_model("hall_roof_unit", (17.0, h + 0.22, -3.0), math.pi)
    meshes = placed_meshes()
    lo, hi = bbox_of(meshes)
    center = (lo + hi) * 0.5
    radius = (hi - lo).length * 0.5
    res = (1600, 900)
    wide_path = os.path.join(outdir, "scenes", "factory_south_wide.png")
    aim_camera(cam, center, g2b_dir((0.46, 0.36, 1.0)), radius, lens=42.0, margin=1.02)
    render_still(sc, cam, res, wide_path)
    # 近景：看板缝、卷帘门、管线感、厂牌与风化
    close_target = g2b_dir((sign_x + 3.0, 3.3, -1.0))
    close_path = os.path.join(outdir, "scenes", "factory_south_close.png")
    aim_camera(cam, close_target, g2b_dir((0.42, 0.14, 1.0)), 8.6, lens=42.0, margin=1.0)
    render_still(sc, cam, (1400, 900), close_path)
    return [wide_path, close_path]


def render_dock_east(outdir):
    sc, cam = reset_scene(samples=32)
    conc = rmat("stage_concrete", (0.30, 0.295, 0.28), rough=0.95)
    dark = rmat("stage_dark", (0.06, 0.06, 0.06), rough=0.95)
    roofm = rmat("stage_roof", (0.24, 0.24, 0.23), rough=0.9)
    add_ground()
    h = 7.0
    x0, x1, z0, z1 = -18.0, 0.0, 0.0, 36.0
    # 东墙：三扇 3.4m 卷帘门 + 两扇 3.0m 窗
    ops = []
    for c in (6.0, 18.0, 30.0):
        ops.append({"a": c - 1.7, "b": c + 1.7, "kind": "door"})
    for c in (12.0, 24.0):
        ops.append({"a": c - 1.5, "b": c + 1.5, "kind": "window", "sill": 1.0, "h": 1.6})
    ops.sort(key=lambda o: o["a"])
    holes = [(o["a"], o["b"], 0.0 if o["kind"] == "door" else o["sill"], 2.6 if o["kind"] == "door" else o["sill"] + o["h"]) for o in ops]
    wall_z_with_holes(z0, z1, x1 - 0.15, 0.30, 0.0, h, holes, conc)
    add_gbox((x1 - x0, h, 0.30), ((x0 + x1) * 0.5, h * 0.5, z0), conc)
    add_gbox((x1 - x0, h, 0.30), ((x0 + x1) * 0.5, h * 0.5, z1), conc)
    add_gbox((0.30, h, z1 - z0), (x0, h * 0.5, (z0 + z1) * 0.5), conc)
    add_gbox((x1 - x0 + 0.01, 0.04, z1 - z0), ((x0 + x1) * 0.5, 0.03, (z0 + z1) * 0.5), dark)
    add_gbox((x1 - x0 + 0.30, 0.30, z1 - z0 + 0.30), ((x0 + x1) * 0.5, h + 0.15, (z0 + z1) * 0.5), roofm)
    facade_run(ops, z0, z1, False, 0.0, math.pi * 0.5, 0.0, "hall_wall_panel", (5.0, 7.0),
               "hall_window", (3.0, 1.6), 5.0, 0.12, h, door_id="hall_roller_door", door_w=4.0)
    for c in (6.0, 18.0, 30.0):
        place_model("dock_canopy", (0.51, 3.2, c), math.pi * 0.5)
    meshes = placed_meshes()
    lo, hi = bbox_of(meshes)
    center = (lo + hi) * 0.5
    radius = (hi - lo).length * 0.5
    path = os.path.join(outdir, "scenes", "dock_east.png")
    aim_camera(cam, center, g2b_dir((1.0, 0.30, 0.38)), radius * 0.86, lens=42.0, margin=1.02)
    render_still(sc, cam, (1600, 900), path)
    close_target = g2b_dir((0.6, 3.0, 18.0))
    close_path = os.path.join(outdir, "scenes", "dock_east_close.png")
    aim_camera(cam, close_target, g2b_dir((1.0, 0.10, 0.22)), 6.4, lens=42.0, margin=1.0)
    render_still(sc, cam, (1400, 900), close_path)
    return [path, close_path]


def render_office_south(outdir):
    sc, cam = reset_scene(samples=32)
    conc = rmat("stage_concrete", (0.30, 0.295, 0.28), rough=0.95)
    dark = rmat("stage_dark", (0.06, 0.06, 0.06), rough=0.95)
    roofm = rmat("stage_roof", (0.24, 0.24, 0.23), rough=0.9)
    add_ground()
    x0, x1, h = -12.5, 12.5, 7.0
    z_front, z_back = 0.0, -16.0
    floor1_h = 3.4; top_h = h - floor1_h
    win_specs = [(0.52, 2.4), (0.78, 2.4)]
    door_specs = [(0.22, 2.8)]
    all_ops = []
    for fi in range(2):
        base = 0.0 if fi == 0 else floor1_h
        ops = []
        if fi == 0:
            for at, w in door_specs:
                c = x0 + at * (x1 - x0)
                ops.append({"a": c - w * 0.5, "b": c + w * 0.5, "kind": "door"})
        for at, w in win_specs:
            c = x0 + at * (x1 - x0)
            ops.append({"a": c - w * 0.5, "b": c + w * 0.5, "kind": "window", "sill": 1.0, "h": 1.6})
        ops.sort(key=lambda o: o["a"])
        all_ops.extend([(o, base) for o in ops])
    holes = [(o["a"], o["b"], base + (0.0 if o["kind"] == "door" else o["sill"]),
              base + (2.6 if o["kind"] == "door" else o["sill"] + o["h"])) for o, base in all_ops]
    wall_x_with_holes(x0, x1, -0.15, 0.30, 0.0, h, holes, conc)
    add_gbox((x1 - x0, h, 0.30), (0.0, h * 0.5, z_back), conc)
    add_gbox((0.30, h, z_front - z_back), (x0, h * 0.5, (z_front + z_back) * 0.5), conc)
    add_gbox((0.30, h, z_front - z_back), (x1, h * 0.5, (z_front + z_back) * 0.5), conc)
    add_gbox((x1 - x0, 0.3, z_front - z_back), (0.0, floor1_h - 0.15, (z_front + z_back) * 0.5), conc)
    add_gbox((x1 - x0 + 0.01, 0.04, -z_back), (0.0, 0.03, z_back * 0.5), dark)
    add_gbox((x1 - x0 + 0.30, 0.30, z_front - z_back + 0.30), (0.0, h + 0.15, (z_front + z_back) * 0.5 - 0.15), roofm)
    # 按 _office_facade：两层各贴一层，二层无门洞符号（hole 仍在但门只放首层）
    f1 = [o for o, b in all_ops if abs(b) < 1e-6]
    f2 = [o for o, b in all_ops if b > 1e-6]
    facade_run(f1, x0, x1, True, 0.0, 0.0, 0.0, "office_wall_panel", (5.0, 3.4),
               "office_window", (1.8, 1.5), 5.0, 0.10, floor1_h, door_id=None)
    # 首层门：只用门洞，窗由上面 facade_run 已处理；这里补门体
    for op in f1:
        if op["kind"] == "door":
            place_model("office_door", ((op["a"] + op["b"]) * 0.5, 0.0, 0.0), 0.0,
                        ((op["b"] - op["a"]) / 1.8, 2.6 / 2.4, 1.0))
    f2_no_door = [o for o in f2 if o["kind"] == "window"]
    facade_run(f2_no_door, x0, x1, True, 0.0, 0.0, floor1_h, "office_wall_panel", (5.0, 3.4),
               "office_window", (1.8, 1.5), 5.0, 0.10, top_h)
    meshes = placed_meshes()
    lo, hi = bbox_of(meshes)
    center = (lo + hi) * 0.5
    radius = (hi - lo).length * 0.5
    path = os.path.join(outdir, "scenes", "office_south.png")
    aim_camera(cam, center, g2b_dir((0.48, 0.32, 1.0)), radius * 0.9, lens=42.0, margin=1.02)
    render_still(sc, cam, (1400, 900), path)
    return [path]


def render_guard_booth(outdir):
    sc, cam = reset_scene(samples=32)
    add_ground()
    empty, meshes = place_model("guard_booth", (0.0, 0.0, 0.0), 0.0, (1.04, 1.04, 1.04))
    lo, hi = bbox_of(meshes)
    center = (lo + hi) * 0.5
    radius = (hi - lo).length * 0.5
    path = os.path.join(outdir, "scenes", "guard_booth.png")
    aim_camera(cam, center, g2b_dir((0.62, 0.28, 1.0)), radius * 0.95, lens=42.0, margin=1.02)
    render_still(sc, cam, (1400, 900), path)
    return [path]


def main():
    opt = parse_args()
    outdir = resolve_outdir(opt)
    only = opt["only"]
    ids = [n for n in KIT if (only is None or n in only)]
    if only is not None:
        bad = [n for n in only if n not in KIT]
        if bad:
            raise SystemExit("unknown model id: %s" % ",".join(bad))
    index = []
    if opt["components"]:
        for name in ids:
            render_component(name, outdir)
            index.append(("component", name, os.path.join(outdir, "components", name + ".png")))
    if opt["scenes"] and only is None:
        for fn in (render_factory_south, render_dock_east, render_office_south, render_guard_booth):
            for p in fn(outdir):
                index.append(("scene", fn.__name__, p))
    txt = os.path.join(outdir, "index.txt")
    with open(txt, "w", encoding="utf-8") as fh:
        for kind, name, path in index:
            fh.write("%s\t%s\t%s\n" % (kind, name, path))
    print("REVIEW DONE %d images -> %s" % (len(index), outdir))


if __name__ == "__main__":
    main()
