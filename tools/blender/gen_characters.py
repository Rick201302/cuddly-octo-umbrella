"""
Procedural first-person hand / sleeve / heavy-armour boss generators for Blender 5.3.

Exports (all under assets/characters/):
  - fp_hand.glb   : Glove, GlovePad, GloveStrap, SleeveUpper, SleeveFore
  - boss_body.glb : BossMesh (skinned to the HumanoidRig 7-bone skeleton)
                    BossUpperArm / BossForeArm / BossGloveR / BossGloveL (unit length, IK driven)

Coordinate conventions
----------------------
glTF export is Y-up, so Blender (x, y, z) becomes Godot (x, z, -y).

* Boss / soldier bodies are authored FACING -Y in Blender, then mirrored on Y
  (like tools/gen_soldier_glb.py) so the character faces Godot -Z.
* The first-person glove is authored directly in the hand's local frame so the
  glTF needs no mirroring:
      fingers  -> Blender +Y   (Godot -Z)
      thumb    -> Blender +X   (Godot +X)
      palm     -> Blender -Z   (Godot -Y, palm side)
      back     -> Blender +Z   (Godot +Y)
  That keeps the hand convention the rest of the game already relies on.
"""

import math
import os
import sys

import bpy
import bmesh
from mathutils import Vector, Matrix

SCRIPT_DIR = os.path.dirname(os.path.abspath(__file__))
TOOLS_DIR = os.path.dirname(SCRIPT_DIR)
PROJ_DIR = os.path.dirname(TOOLS_DIR)
OUT_DIR = os.path.join(PROJ_DIR, "assets", "characters")
os.makedirs(OUT_DIR, exist_ok=True)

sys.path.insert(0, TOOLS_DIR)
import gen_soldier_glb as G  # noqa: E402  (reuse material/armature/skinning helpers)


# ---------------------------------------------------------------- utilities

def clear_scene():
    bpy.ops.wm.read_factory_settings(use_empty=True)


def make_material(name, color, metallic=0.0, roughness=0.8):
    return G.make_material(name, color, metallic, roughness)


def _ring_point(section, ang, axis):
    """Cross-section point for one section description."""
    u = section.get("u", 0.02)
    v = section.get("v", 0.02)
    w = section.get("w", v)
    sq = section.get("sq", 0.0)
    off = section.get("off", 0.0)
    t = section["t"]
    ca = math.cos(ang)
    sa = math.sin(ang)
    if sq > 0.0:
        p = 2.0 + sq * 1.6
        x = math.copysign(abs(ca) ** (2.0 / p), ca) * u
        s = math.copysign(abs(sa) ** (2.0 / p), sa)
    else:
        x = ca * u
        s = sa
    ext = v if s >= 0.0 else w
    if axis == "Y":
        return Vector((x, t, s * ext + off))
    if axis == "X":
        # cross-section lives in the YZ plane
        return Vector((t, s * ext + off, x))
    # axis "Z": cross-section lives in the XY plane
    return Vector((x, s * ext + off, t))


def loft(name, sections, mat, axis="Y", n=16, cap_start=True, cap_end=True):
    """Loft a tube through cross-sections.

    section keys:
      t   position along the loft axis
      u   half width (first perpendicular axis)
      v   half extent on the +second-perpendicular side
      w   half extent on the -second-perpendicular side (defaults to v)
      sq  squareness 0 (ellipse) .. 1 (boxy)
      off offset of the section centre along the second perpendicular axis
    """
    bm = bmesh.new()
    rings = []
    for section in sections:
        ring = []
        for k in range(n):
            ring.append(bm.verts.new(_ring_point(section, 2.0 * math.pi * k / n, axis)))
        rings.append(ring)
    bm.verts.ensure_lookup_table()
    for i in range(len(rings) - 1):
        r0 = rings[i]
        r1 = rings[i + 1]
        for k in range(n):
            j = (k + 1) % n
            try:
                bm.faces.new((r0[k], r0[j], r1[j], r1[k]))
            except ValueError:
                pass
    if cap_start:
        try:
            bm.faces.new(list(reversed(rings[0])))
        except ValueError:
            pass
    if cap_end:
        try:
            bm.faces.new(rings[-1])
        except ValueError:
            pass
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    mesh = bpy.data.meshes.new(name)
    bm.to_mesh(mesh)
    bm.free()
    obj = bpy.data.objects.new(name, mesh)
    bpy.context.collection.objects.link(obj)
    obj.data.materials.append(mat)
    for f in obj.data.polygons:
        f.use_smooth = True
    return obj


def sweep(name, pts, radii, mat, n=10, cap_start=True, cap_end=True, squash=1.0):
    """Sweep a circular profile along a polyline (parallel transport frame)."""
    bm = bmesh.new()
    pts = [Vector(p) for p in pts]
    tangents = []
    for i in range(len(pts)):
        if i == 0:
            t = pts[1] - pts[0]
        elif i == len(pts) - 1:
            t = pts[-1] - pts[-2]
        else:
            t = pts[i + 1] - pts[i - 1]
        tangents.append(t.normalized())
    ref = Vector((0.0, 0.0, 1.0))
    if abs(tangents[0].dot(ref)) > 0.9:
        ref = Vector((1.0, 0.0, 0.0))
    normal = (ref - tangents[0] * ref.dot(tangents[0])).normalized()
    rings = []
    for i, p in enumerate(pts):
        if i > 0:
            normal = normal - tangents[i] * normal.dot(tangents[i])
            if normal.length < 1e-6:
                alt = Vector((0.0, 0.0, 1.0)) if abs(tangents[i].z) < 0.9 else Vector((1.0, 0.0, 0.0))
                normal = alt - tangents[i] * alt.dot(tangents[i])
            normal = normal.normalized()
        binorm = tangents[i].cross(normal).normalized()
        ring = []
        for k in range(n):
            a = 2.0 * math.pi * k / n
            r = radii[i]
            ring.append(bm.verts.new(p + normal * (math.cos(a) * r)
                                     + binorm * (math.sin(a) * r * squash)))
        rings.append(ring)
    bm.verts.ensure_lookup_table()
    for i in range(len(rings) - 1):
        r0 = rings[i]
        r1 = rings[i + 1]
        for k in range(n):
            j = (k + 1) % n
            try:
                bm.faces.new((r0[k], r0[j], r1[j], r1[k]))
            except ValueError:
                pass
    if cap_start:
        try:
            bm.faces.new(list(reversed(rings[0])))
        except ValueError:
            pass
    if cap_end:
        try:
            bm.faces.new(rings[-1])
        except ValueError:
            pass
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    mesh = bpy.data.meshes.new(name)
    bm.to_mesh(mesh)
    bm.free()
    obj = bpy.data.objects.new(name, mesh)
    bpy.context.collection.objects.link(obj)
    obj.data.materials.append(mat)
    for f in obj.data.polygons:
        f.use_smooth = True
    return obj


def bevel_box(name, center, size, mat, bevel_width=0.010, segments=2, rot_deg=(0.0, 0.0, 0.0)):
    return G.create_bevel_box(name, center, size, mat, bevel_width, segments, rot_deg)


def ellipsoid(name, center, radii, mat, segments=16, rings=8):
    bm = bmesh.new()
    bmesh.ops.create_uvsphere(bm, u_segments=segments, v_segments=rings, radius=1.0)
    bmesh.ops.scale(bm, vec=radii, verts=bm.verts)
    mesh = bpy.data.meshes.new(name)
    bm.to_mesh(mesh)
    bm.free()
    obj = bpy.data.objects.new(name, mesh)
    bpy.context.collection.objects.link(obj)
    obj.location = center
    obj.data.materials.append(mat)
    for f in obj.data.polygons:
        f.use_smooth = True
    return obj


def join_objects(objects, name):
    bpy.ops.object.select_all(action="DESELECT")
    for o in objects:
        o.select_set(True)
    bpy.context.view_layer.objects.active = objects[0]
    bpy.ops.object.join()
    obj = bpy.context.view_layer.objects.active
    obj.name = name
    return obj


def export_glb(path):
    bpy.ops.export_scene.gltf(
        filepath=path,
        export_format="GLB",
        export_yup=True,
        export_apply=True,
        export_materials="EXPORT",
        # 顶点色必须显式导出：默认按材质名找颜色层，我们的层叫 "Col"。
        export_vertex_color="ACTIVE",
        export_all_vertex_colors=True,
    )
    print("Exported:", path)


# ------------------------------------------------------- first person glove

## 手指在 Blender 里指向 +Y，掌面朝 -Z（= Godot 的 -Y 掌侧）。
GLOVE_ORIGIN = Vector((0.0, 0.0, 0.0))

## 四指在 Godot 局部空间的 x（拇指在 +X，所以食指最靠 +X）。
FINGER_X = (0.029, 0.010, -0.009, -0.027)
FINGER_LEN = (
    (0.039, 0.024, 0.017),   # index
    (0.042, 0.026, 0.018),   # middle
    (0.039, 0.024, 0.017),   # ring
    (0.031, 0.019, 0.015),   # pinky
)
FINGER_ANGLE = (
    (30.0, 78.0, 108.0),
    (32.0, 82.0, 112.0),
    (30.0, 78.0, 108.0),
    (26.0, 72.0, 100.0),
)
FINGER_RADIUS = (
    (0.0092, 0.0084, 0.0074, 0.0060),
    (0.0094, 0.0086, 0.0076, 0.0062),
    (0.0090, 0.0082, 0.0072, 0.0058),
    (0.0082, 0.0074, 0.0064, 0.0052),
)


def build_glove(mat_glove, mat_pad, mat_strap):
    """Tactical glove: palm shell + curled fingers + thumb + knuckle pad + cuff."""
    parts = []

    # ---- palm shell and wrist cuff (lofted along Blender Y) ----
    # t is Blender Y; u = half width (X); v = half thickness on the back (+Z);
    # w = half thickness on the palm side (-Z).
    palm_sections = [
        {"t": -0.078, "u": 0.039, "v": 0.036, "w": 0.033, "sq": 0.00},
        {"t": -0.070, "u": 0.038, "v": 0.035, "w": 0.032, "sq": 0.00},
        {"t": -0.058, "u": 0.036, "v": 0.033, "w": 0.030, "sq": 0.05},
        {"t": -0.042, "u": 0.036, "v": 0.031, "w": 0.027, "sq": 0.10},
        {"t": -0.028, "u": 0.040, "v": 0.027, "w": 0.023, "sq": 0.16},
        {"t": -0.012, "u": 0.043, "v": 0.022, "w": 0.019, "sq": 0.26},
        {"t": 0.005, "u": 0.044, "v": 0.019, "w": 0.018, "sq": 0.40},
        {"t": 0.020, "u": 0.042, "v": 0.017, "w": 0.017, "sq": 0.45},
        {"t": 0.032, "u": 0.037, "v": 0.015, "w": 0.014, "sq": 0.40},
    ]
    palm = loft("Glove", palm_sections, mat_glove, axis="Y", n=20,
                cap_start=False, cap_end=True)
    parts.append(palm)

    # ---- four curled fingers ----
    for i in range(4):
        fx = FINGER_X[i]
        lengths = FINGER_LEN[i]
        angles = FINGER_ANGLE[i]
        radii = FINGER_RADIUS[i]
        # knuckle start: on the palm front edge, slightly on the palm side
        p = Vector((fx, 0.030, -0.003))
        pts = [p.copy()]
        rads = [radii[0]]
        for seg in range(3):
            ang = math.radians(angles[seg])
            # direction: along +Y (fingers) curling toward -Z (palm side)
            d = Vector((0.0, math.cos(ang), -math.sin(ang)))
            p = p + d * lengths[seg]
            pts.append(p.copy())
            rads.append(radii[seg + 1])
        # slight inward drift so the fingers converge like a real grip
        drift = -0.004 * (fx / 0.030)
        for k in range(1, len(pts)):
            pts[k] = pts[k] + Vector((drift * (k / (len(pts) - 1.0)), 0.0, 0.0))
        parts.append(sweep("Finger%d" % i, pts, rads, mat_glove, n=10,
                            squash=0.92))

    # ---- thumb: base at the thenar, out to the side, then curled in ----
    thumb_pts = [
        Vector((0.033, -0.016, -0.002)),
        Vector((0.043, -0.004, -0.004)),
        Vector((0.052, 0.014, -0.011)),
        Vector((0.054, 0.034, -0.020)),
        Vector((0.043, 0.048, -0.028)),
        Vector((0.032, 0.052, -0.032)),
    ]
    thumb_r = [0.0122, 0.0116, 0.0106, 0.0098, 0.0086, 0.0074]
    parts.append(sweep("Thumb", thumb_pts, thumb_r, mat_glove, n=10, squash=0.9))

    # ---- knuckle pad: four pads over the MCP joints ----
    for i in range(4):
        fx = FINGER_X[i]
        parts.append(ellipsoid(
            "Knuckle%d" % i,
            Vector((fx, 0.029, 0.013)),
            Vector((0.0130, 0.0110, 0.0042)),
            mat_pad, segments=14, rings=7))
    # pad backing strip across the knuckles
    parts.append(loft("KnuckleStrip", [
        {"t": 0.014, "u": 0.036, "v": 0.005, "w": 0.003, "sq": 0.2},
        {"t": 0.022, "u": 0.037, "v": 0.005, "w": 0.003, "sq": 0.2},
        {"t": 0.030, "u": 0.035, "v": 0.005, "w": 0.003, "sq": 0.2},
    ], mat_pad, axis="Y", n=16, cap_start=True, cap_end=True))

    # ---- wrist cuff: velcro strap band + stitch ring ----
    parts.append(loft("CuffStrap", [
        {"t": -0.072, "u": 0.0402, "v": 0.0372, "w": 0.0342, "sq": 0.0},
        {"t": -0.062, "u": 0.0408, "v": 0.0378, "w": 0.0348, "sq": 0.0},
        {"t": -0.052, "u": 0.0392, "v": 0.0362, "w": 0.0332, "sq": 0.0},
    ], mat_strap, axis="Y", n=20, cap_start=False, cap_end=False))
    # pull tab on the strap
    parts.append(bevel_box("CuffTab", (0.040, -0.064, 0.004),
                           (0.020, 0.016, 0.006), mat_strap, 0.002, 2))
    # stitch ring at the cuff mouth
    parts.append(loft("CuffStitch", [
        {"t": -0.0762, "u": 0.0396, "v": 0.0366, "w": 0.0336, "sq": 0.0},
        {"t": -0.0740, "u": 0.0396, "v": 0.0366, "w": 0.0336, "sq": 0.0},
    ], mat_strap, axis="Y", n=20, cap_start=False, cap_end=False))

    return parts


def build_sleeves(mat_sleeve):
    """Unit length (1 m along Blender Z) sleeves for the two bone IK arm."""
    parts = []
    upper = [
        {"t": -0.50, "u": 0.062, "v": 0.062, "w": 0.062, "sq": 0.0},
        {"t": -0.44, "u": 0.065, "v": 0.065, "w": 0.065, "sq": 0.0},
        {"t": -0.34, "u": 0.061, "v": 0.061, "w": 0.061, "sq": 0.0},
        {"t": -0.10, "u": 0.055, "v": 0.055, "w": 0.055, "sq": 0.0},
        {"t": 0.16, "u": 0.050, "v": 0.050, "w": 0.050, "sq": 0.0},
        {"t": 0.38, "u": 0.047, "v": 0.047, "w": 0.047, "sq": 0.0},
        {"t": 0.50, "u": 0.046, "v": 0.046, "w": 0.046, "sq": 0.0},
    ]
    parts.append(loft("SleeveUpper", upper, mat_sleeve, axis="Z", n=16))
    # shoulder seam ring
    parts.append(loft("SleeveUpperSeam", [
        {"t": -0.38, "u": 0.0625, "v": 0.0625, "w": 0.0625, "sq": 0.0},
        {"t": -0.36, "u": 0.0625, "v": 0.0625, "w": 0.0625, "sq": 0.0},
    ], mat_sleeve, axis="Z", n=16, cap_start=False, cap_end=False))

    fore = [
        {"t": -0.50, "u": 0.050, "v": 0.050, "w": 0.050, "sq": 0.0},
        {"t": -0.34, "u": 0.047, "v": 0.047, "w": 0.047, "sq": 0.0},
        {"t": -0.12, "u": 0.039, "v": 0.039, "w": 0.039, "sq": 0.0},
        {"t": 0.10, "u": 0.034, "v": 0.034, "w": 0.034, "sq": 0.0},
        {"t": 0.30, "u": 0.033, "v": 0.033, "w": 0.033, "sq": 0.0},
        {"t": 0.40, "u": 0.034, "v": 0.034, "w": 0.034, "sq": 0.0},
        {"t": 0.46, "u": 0.036, "v": 0.036, "w": 0.036, "sq": 0.0},
        {"t": 0.50, "u": 0.035, "v": 0.035, "w": 0.035, "sq": 0.0},
    ]
    parts.append(loft("SleeveFore", fore, mat_sleeve, axis="Z", n=16))
    return parts


def build_fp_hand():
    clear_scene()
    mat_glove = make_material("MatGlove", (0.075, 0.072, 0.068), 0.0, 0.72)
    mat_pad = make_material("MatGlovePad", (0.042, 0.040, 0.038), 0.05, 0.60)
    mat_strap = make_material("MatGloveStrap", (0.30, 0.29, 0.27), 0.0, 0.88)
    mat_sleeve = make_material("MatSleeve", (0.145, 0.150, 0.130), 0.0, 0.92)

    glove_parts = build_glove(mat_glove, mat_pad, mat_strap)
    sleeve_parts = build_sleeves(mat_sleeve)
    # 每个零件单独烘一次顶点 AO：手指之间的夹缝、指关节的褶皱会自然变暗。
    # 零件之间不互相遮挡（手套是分件导出的），够用了。
    for obj in glove_parts:
        G.add_vertex_colors(obj)
        G.bake_ao(obj, rays=12, max_dist=0.055, strength=0.7, offset=0.003)
    # 袖子是单位长度网格（运行时缩放 Y），不烘 AO，否则会被拉成一条条脏斑。
    for obj in sleeve_parts:
        G.add_vertex_colors(obj)
    export_glb(os.path.join(OUT_DIR, "fp_hand.glb"))



# ------------------------------------------------------------ heavy boss body

## 在椭圆面上摆一块装甲板：ang 是绕 Y 轴的角度（0 = 正前方），face=-1 胸前 / +1 背后。
def armor_panel(name, ang, z, rx, ry, size, mat, face, bevel=0.008):
    px = rx * math.sin(ang)
    py = -ry * math.cos(ang) * face
    return bevel_box(name, (px, py, z), size, mat, bevel, 2,
                      (0.0, math.degrees(-ang), 0.0))


def build_boss_body(mat_cloth, mat_plate, mat_panel, mat_metal, mat_mask):
    """重型护甲角色：躯干 + 方格黑甲 + 护膝护胫 + Altyn 全罩盔 + 双滤罐面具。
    骨骼仍是 HumanoidRig 那 7 根（pelvis/spine/head/thigh_l/thigh_r/shin_l/shin_r）。
    """
    parts = []

    # ---- 躯干 / 骨盆（内衬） ----
    parts.append(loft("BossTorso", [
        {"t": 0.76, "u": 0.132, "v": 0.094, "w": 0.094, "sq": 0.40},
        {"t": 0.86, "u": 0.160, "v": 0.110, "w": 0.110, "sq": 0.45},
        {"t": 0.96, "u": 0.168, "v": 0.116, "w": 0.116, "sq": 0.45},
        {"t": 1.05, "u": 0.158, "v": 0.110, "w": 0.110, "sq": 0.35},
        {"t": 1.14, "u": 0.164, "v": 0.112, "w": 0.114, "sq": 0.35},
        {"t": 1.24, "u": 0.184, "v": 0.122, "w": 0.126, "sq": 0.40},
        {"t": 1.33, "u": 0.200, "v": 0.126, "w": 0.128, "sq": 0.45},
        {"t": 1.40, "u": 0.180, "v": 0.110, "w": 0.110, "sq": 0.35},
        {"t": 1.455, "u": 0.104, "v": 0.088, "w": 0.088, "sq": 0.10},
    ], mat_cloth, axis="Z", n=20))

    # ---- 胸背主装甲（哑黑底板） ----
    parts.append(loft("BossArmorShell", [
        {"t": 1.00, "u": 0.168, "v": 0.120, "w": 0.124, "sq": 0.55},
        {"t": 1.10, "u": 0.176, "v": 0.124, "w": 0.130, "sq": 0.60},
        {"t": 1.22, "u": 0.194, "v": 0.134, "w": 0.140, "sq": 0.62},
        {"t": 1.33, "u": 0.210, "v": 0.138, "w": 0.142, "sq": 0.62},
        {"t": 1.40, "u": 0.188, "v": 0.120, "w": 0.122, "sq": 0.50},
        {"t": 1.445, "u": 0.112, "v": 0.094, "w": 0.094, "sq": 0.15},
    ], mat_plate, axis="Z", n=20))

    # ---- 方格黑甲面板：胸 4x3、背 4x3，沿弧面铺，缝里露出黑底板 ----
    for face in (-1.0, 1.0):
        for row in range(3):
            z = 1.10 + float(row) * 0.108
            for col in range(4):
                ang = (float(col) - 1.5) * 0.40
                armor_panel("BossPanel_%d_%d_%d" % (int(face), row, col),
                            ang, z, 0.198, 0.142, (0.082, 0.086, 0.016),
                            mat_panel, face, 0.006)

    # ---- 腰带 ----
    parts.append(loft("BossBelt", [
        {"t": 0.97, "u": 0.170, "v": 0.122, "w": 0.122, "sq": 0.5},
        {"t": 1.04, "u": 0.178, "v": 0.128, "w": 0.128, "sq": 0.5},
    ], mat_plate, axis="Z", n=20))

    # ---- 肩甲 + 肩颈连接片 ----
    for side in (-1.0, 1.0):
        parts.append(ellipsoid("BossPauldron_%d" % int(side),
                                (side * 0.185, 0.0, 1.330),
                                (0.108, 0.100, 0.084), mat_plate,
                                segments=18, rings=9))
        parts.append(ellipsoid("BossPauldronTrim_%d" % int(side),
                                (side * 0.192, 0.0, 1.392),
                                (0.086, 0.082, 0.028), mat_panel,
                                segments=16, rings=8))
        parts.append(bevel_box("BossNeckGuard_%d" % int(side),
                               (side * 0.086, 0.010, 1.428),
                               (0.078, 0.120, 0.055), mat_plate, 0.012, 2))

    # ---- 腿：护腿 + 护膝 + 胫甲 + 靴子 ----
    for side in (-1.0, 1.0):
        ox = side * 0.138
        tag = int(side)
        parts.append(loft("BossThigh_%d" % tag, [
            {"t": 0.96, "u": 0.100, "v": 0.102, "w": 0.102, "sq": 0.15},
            {"t": 0.86, "u": 0.100, "v": 0.102, "w": 0.102, "sq": 0.12},
            {"t": 0.72, "u": 0.092, "v": 0.094, "w": 0.094, "sq": 0.10},
            {"t": 0.58, "u": 0.082, "v": 0.084, "w": 0.084, "sq": 0.10},
            {"t": 0.50, "u": 0.078, "v": 0.080, "w": 0.080, "sq": 0.10},
        ], mat_cloth, axis="Z", n=16))
        parts.append(bevel_box("BossThighPlate_%d" % tag,
                               (ox, -0.088, 0.755),
                               (0.152, 0.042, 0.330), mat_plate, 0.022, 3))
        parts.append(bevel_box("BossThighTrim_%d" % tag,
                               (ox, -0.110, 0.755),
                               (0.106, 0.018, 0.240), mat_panel, 0.008, 2))
        parts.append(ellipsoid("BossKnee_%d" % tag,
                               (ox, -0.050, 0.476),
                               (0.084, 0.072, 0.080), mat_plate,
                               segments=16, rings=8))
        parts.append(bevel_box("BossKneeTrim_%d" % tag,
                               (ox, -0.098, 0.468),
                               (0.088, 0.030, 0.072), mat_panel, 0.008, 2))
        parts.append(loft("BossShin_%d" % tag, [
            {"t": 0.46, "u": 0.074, "v": 0.076, "w": 0.076, "sq": 0.12},
            {"t": 0.38, "u": 0.076, "v": 0.080, "w": 0.080, "sq": 0.12},
            {"t": 0.26, "u": 0.064, "v": 0.068, "w": 0.068, "sq": 0.10},
            {"t": 0.14, "u": 0.054, "v": 0.058, "w": 0.058, "sq": 0.10},
        ], mat_cloth, axis="Z", n=16))
        parts.append(bevel_box("BossGreave_%d" % tag,
                               (ox, -0.050, 0.300),
                               (0.130, 0.062, 0.290), mat_plate, 0.020, 3))
        parts.append(loft("BossBootCollar_%d" % tag, [
            {"t": 0.145, "u": 0.066, "v": 0.068, "w": 0.068, "sq": 0.1},
            {"t": 0.105, "u": 0.068, "v": 0.072, "w": 0.072, "sq": 0.1},
            {"t": 0.070, "u": 0.068, "v": 0.074, "w": 0.074, "sq": 0.1},
        ], mat_plate, axis="Z", n=14))
        # 靴子：沿 -Y 往前伸（角色面朝 -Y）
        boot = loft("BossBoot_%d" % tag, [
            {"t": 0.085, "u": 0.052, "v": 0.040, "w": 0.040, "sq": 0.3, "off": 0.078},
            {"t": 0.030, "u": 0.060, "v": 0.048, "w": 0.044, "sq": 0.3, "off": 0.038},
            {"t": -0.045, "u": 0.062, "v": 0.050, "w": 0.042, "sq": 0.3, "off": -0.012},
            {"t": -0.120, "u": 0.058, "v": 0.042, "w": 0.034, "sq": 0.3, "off": -0.060},
            {"t": -0.172, "u": 0.046, "v": 0.030, "w": 0.026, "sq": 0.3, "off": -0.086},
        ], mat_plate, axis="Y", n=16)
        boot.location = (ox, 0.0, 0.0)
        parts.append(boot)

    # ---- Altyn 式全罩盔 ----
    parts.append(loft("BossHelmet", [
        {"t": 1.485, "u": 0.118, "v": 0.120, "w": 0.118, "sq": 0.25},
        {"t": 1.545, "u": 0.126, "v": 0.130, "w": 0.126, "sq": 0.25},
        {"t": 1.615, "u": 0.132, "v": 0.138, "w": 0.132, "sq": 0.22},
        {"t": 1.690, "u": 0.126, "v": 0.132, "w": 0.126, "sq": 0.18},
        {"t": 1.755, "u": 0.098, "v": 0.104, "w": 0.098, "sq": 0.12},
        {"t": 1.790, "u": 0.052, "v": 0.056, "w": 0.052, "sq": 0.05},
    ], mat_plate, axis="Z", n=20))
    # Altyn 的特征是正面一条窄观察缝，不是一整块护目镜。
    # 观察缝要压在头盔壳前面，不然整块陷在壳里，看着像浮空的几条黑板。
    # 观察面：整块暗面板，Altyn 的窄缝只是一条亮线，不要拆成三块扁盒。
    parts.append(bevel_box("BossVisor", (0.0, -0.140, 1.636),
                           (0.178, 0.030, 0.046), mat_mask, 0.010, 2))
    # 缝里一条金属反光条：眼睛的位置才立得住
    parts.append(bevel_box("BossVisorLens", (0.0, -0.158, 1.636),
                           (0.140, 0.012, 0.010), mat_metal, 0.003, 2))
    # 眉檐：全罩盔前檐压下来，观察缝才在阴影里
    parts.append(bevel_box("BossBrow", (0.0, -0.148, 1.678),
                           (0.206, 0.042, 0.036), mat_plate, 0.010, 2))
    for side in (-1.0, 1.0):
        parts.append(bevel_box("BossCheek_%d" % int(side),
                               (side * 0.114, -0.012, 1.552),
                               (0.028, 0.108, 0.150), mat_plate, 0.010, 2))

    # ---- 防毒面具：橡胶面罩 + 两侧滤罐 + 滤网 ----
    parts.append(bevel_box("BossMask", (0.0, -0.090, 1.528),
                           (0.138, 0.076, 0.130), mat_mask, 0.022, 3))
    parts.append(bevel_box("BossMaskChin", (0.0, -0.068, 1.460),
                           (0.108, 0.062, 0.056), mat_mask, 0.016, 2))
    # 面具两侧的滤罐与滤网留在程序化那侧（enemy.gd 的 _build_boss_armor），
    # 自检要数 head 下面的圆柱网格，烘进蒙皮网格就数不到了。

    # 面具上的单眼镜筒
    parts.append(bevel_box("BossEye", (0.050, -0.132, 1.606),
                           (0.048, 0.026, 0.030), mat_metal, 0.006, 2))
    # 钢制护颈
    parts.append(loft("BossCollar", [
        {"t": 1.412, "u": 0.130, "v": 0.128, "w": 0.128, "sq": 0.2},
        {"t": 1.470, "u": 0.122, "v": 0.120, "w": 0.120, "sq": 0.2},
    ], mat_plate, axis="Z", n=18))
    return parts


def build_boss_arms(mat_cloth, mat_plate):
    """Boss 的手臂是 IK 驱动的（不蒙皮），单独导出单位长度网格。
    沿 Blender Z 建，Godot 里缩放 Y 就能套到任意肘距上。"""
    parts = []
    parts.append(loft("BossUpperArm", [
        {"t": -0.50, "u": 0.068, "v": 0.068, "w": 0.068, "sq": 0.0},
        {"t": -0.36, "u": 0.070, "v": 0.070, "w": 0.070, "sq": 0.0},
        {"t": -0.05, "u": 0.062, "v": 0.062, "w": 0.062, "sq": 0.0},
        {"t": 0.25, "u": 0.057, "v": 0.057, "w": 0.057, "sq": 0.0},
        {"t": 0.50, "u": 0.056, "v": 0.056, "w": 0.056, "sq": 0.0},
    ], mat_cloth, axis="Z", n=16))
    parts.append(ellipsoid("BossElbow", (0.0, 0.0, 0.5),
                            (0.058, 0.058, 0.055), mat_plate,
                            segments=14, rings=7))
    parts.append(loft("BossForeArm", [
        {"t": -0.50, "u": 0.058, "v": 0.058, "w": 0.058, "sq": 0.0},
        {"t": -0.30, "u": 0.054, "v": 0.054, "w": 0.054, "sq": 0.0},
        {"t": -0.05, "u": 0.048, "v": 0.048, "w": 0.048, "sq": 0.0},
        {"t": 0.28, "u": 0.045, "v": 0.045, "w": 0.045, "sq": 0.0},
        {"t": 0.50, "u": 0.046, "v": 0.046, "w": 0.046, "sq": 0.0},
    ], mat_cloth, axis="Z", n=16))
    parts.append(bevel_box("BossForePlate", (0.0, -0.046, 0.06),
                           (0.098, 0.030, 0.240), mat_plate, 0.014, 2))
    return parts


def build_boss_gloves(mat_glove, mat_plate):
    """Boss 戴重机枪手甲：厚手掌 + 四根粗短手指 + 拇指 + 背甲板。
    轴约定和第一人称手套一致：手指 +Y（Godot -Z）、拇指 +X、掌面 -Z。"""
    parts = []
    for name in ("BossGloveR", "BossGloveL"):
        parts.append(loft(name + "_Palm", [
            {"t": -0.022, "u": 0.052, "v": 0.030, "w": 0.026, "sq": 0.50},
            {"t": 0.010, "u": 0.058, "v": 0.033, "w": 0.029, "sq": 0.50},
            {"t": 0.040, "u": 0.050, "v": 0.028, "w": 0.024, "sq": 0.40},
        ], mat_glove, axis="Y", n=16))
        # 四根粗短手指，向掌面（-Z）卷
        for i in range(4):
            fx = 0.036 - float(i) * 0.024
            pts = [Vector((fx, 0.042, -0.002))]
            rads = [0.0115]
            for seg in range(3):
                ang = math.radians(28.0 + seg * 42.0)
                d = Vector((0.0, math.cos(ang), -math.sin(ang)))
                pts.append(pts[-1] + d * (0.030 - float(seg) * 0.004))
                rads.append(0.0105 - float(seg) * 0.0012)
            parts.append(sweep(name + "_Finger%d" % i, pts, rads, mat_glove,
                                n=9, squash=0.92))
        # 拇指
        parts.append(sweep(name + "_Thumb", [
            Vector((0.042, -0.012, -0.002)),
            Vector((0.056, 0.002, -0.006)),
            Vector((0.060, 0.024, -0.014)),
            Vector((0.052, 0.038, -0.022)),
        ], [0.0125, 0.0115, 0.0100, 0.0084], mat_glove, n=9, squash=0.9))
        # 手背装甲板
        parts.append(bevel_box(name + "_BackPlate", (0.0, 0.036, 0.030),
                               (0.098, 0.020, 0.070), mat_plate, 0.008, 2))
        parts.append(bevel_box(name + "_Cuff", (0.0, -0.026, 0.030),
                               (0.100, 0.026, 0.060), mat_plate, 0.010, 2))
    return parts


def build_boss():
    """Boss 身体：蒙皮到 7 根骨 + 单独的手臂 / 手甲网格（IK 驱动）。"""
    clear_scene()
    mat_cloth = make_material("MatBossCloth", (0.085, 0.088, 0.080), 0.0, 0.92)
    mat_plate = make_material("MatBossPlate", (0.042, 0.042, 0.046), 0.25, 0.58)
    mat_panel = make_material("MatBossPanel", (0.105, 0.105, 0.112), 0.30, 0.48)
    mat_metal = make_material("MatBossMetal", (0.150, 0.150, 0.160), 0.80, 0.32)
    mat_mask = make_material("MatBossMask", (0.028, 0.028, 0.030), 0.0, 0.68)
    mat_glove = make_material("MatBossGlove", (0.060, 0.058, 0.055), 0.0, 0.70)

    body_parts = build_boss_body(mat_cloth, mat_plate, mat_panel, mat_metal, mat_mask)
    arm_obj = G.create_armature()
    body = G.join_and_skin(body_parts, arm_obj)
    body.name = "BossMesh"

    arm_parts = build_boss_arms(mat_cloth, mat_plate)
    glove_parts = build_boss_gloves(mat_glove, mat_plate)

    for obj in [body] + arm_parts + glove_parts:
        G.add_vertex_colors(obj)
    G.bake_ao(body, rays=16, max_dist=0.30, strength=0.62)
    # 手臂是单位长度网格（运行时缩放 Y），不烘 AO，避免圆柱上出现脏斑。
    for obj in glove_parts:
        G.bake_ao(obj, rays=10, max_dist=0.05, strength=0.7, offset=0.003)

    export_glb(os.path.join(OUT_DIR, "boss_body.glb"))


def main():
    build_fp_hand()
    build_boss()


if __name__ == "__main__":
    main()
