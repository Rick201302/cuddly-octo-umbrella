"""
Procedural high-detail rigged tactical soldier generator for Blender 5.3.
Exports:
  - assets/characters/soldier_body.glb  (skinned to HumanoidRig 7-bone skeleton)
  - assets/characters/soldier_arms.glb  (sculpted upper_arm, forearm, glove_r, glove_l)

Coordinate convention in Blender (before glTF +Y-up export):
  +X = character right
  -Y = character forward
  +Z = up (ground = 0.0, pelvis = 0.95, spine = 1.15, head = 1.56, top = 1.75)
"""

import math
import os
import bpy
import bmesh
from mathutils import Vector, Matrix, Euler


SCRIPT_DIR = os.path.dirname(os.path.abspath(__file__))
PROJ_DIR = os.path.dirname(SCRIPT_DIR)
OUT_DIR = os.path.join(PROJ_DIR, "assets", "characters")
os.makedirs(OUT_DIR, exist_ok=True)


def clear_scene():
    bpy.ops.wm.read_factory_settings(use_empty=True)


def make_material(name, color, metallic=0.0, roughness=0.8):
    mat = bpy.data.materials.new(name=name)
    mat.use_nodes = True
    bsdf = mat.node_tree.nodes.get("Principled BSDF")
    if bsdf:
        bsdf.inputs["Base Color"].default_value = (*color, 1.0)
        bsdf.inputs["Metallic"].default_value = metallic
        bsdf.inputs["Roughness"].default_value = roughness
    return mat



def add_vertex_colors(obj, name="Col"):
    """给网格补一层顶点色（默认全白）。

    Godot 的 vertex_color_use_as_albedo 在网格没有 COLOR_0 时会按黑色算，
    整个人会变成剪影。所以凡是开了顶点色的网格都必须先有这一层。
    """
    mesh = obj.data
    attr = None
    index = 0
    for i in range(len(mesh.color_attributes)):
        if mesh.color_attributes[i].name == name:
            attr = mesh.color_attributes[i]
            index = i
            break
    if attr is None:
        attr = mesh.color_attributes.new(name=name, type="FLOAT_COLOR", domain="CORNER")
        index = len(mesh.color_attributes) - 1
    for i in range(len(mesh.loops)):
        attr.data[i].color = (1.0, 1.0, 1.0, 1.0)
    mesh.color_attributes.active_color_index = index
    mesh.color_attributes.render_color_index = index
    return attr


def bake_ao(obj, rays=16, max_dist=0.26, strength=0.7, offset=0.010):
    """顶点 AO：朝法线半球打 N 条射线，命中越多说明越被遮住，越暗。

    Blender 5.x 已经删掉 bpy.ops.object.visual_calculate_ao，
    只能用 BVH 自己算。射线方向用斐波那契半球分布，结果可复现。
    """
    from mathutils.bvhtree import BVHTree

    mesh = obj.data
    attr = add_vertex_colors(obj)
    depsgraph = bpy.context.evaluated_depsgraph_get()
    bvh = BVHTree.FromObject(obj.evaluated_get(depsgraph), depsgraph)

    dirs = []
    for i in range(rays):
        t = (i + 0.5) / float(rays)
        cos_t = math.sqrt(max(0.0, 1.0 - t))
        sin_t = math.sqrt(t)
        phi = (i * 2.399963229728653) % (2.0 * math.pi)
        dirs.append(Vector((cos_t * math.cos(phi), cos_t * math.sin(phi), sin_t)))

    values = []
    for v in mesh.vertices:
        nrm = v.normal
        if nrm.length < 1e-6:
            values.append(1.0)
            continue
        nrm = nrm.normalized()
        ref = Vector((0.0, 0.0, 1.0)) if abs(nrm.z) < 0.9 else Vector((1.0, 0.0, 0.0))
        t1 = (ref - nrm * ref.dot(nrm)).normalized()
        t2 = nrm.cross(t1)
        origin = v.co + nrm * offset
        hits = 0
        for d in dirs:
            w = (t1 * d.x + t2 * d.y + nrm * d.z).normalized()
            hit = bvh.ray_cast(origin, w, max_dist)
            if hit[0] is not None:
                hits += 1
        values.append(1.0 - (hits / float(rays)) * strength)

    tint_attr = mesh.color_attributes.get("Tint")
    for loop in mesh.loops:
        val = max(0.0, min(1.0, values[loop.vertex_index]))
        if tint_attr is not None:
            tc = tint_attr.data[loop.index].color
            attr.data[loop.index].color = (val * tc[0], val * tc[1], val * tc[2], 1.0)
        else:
            attr.data[loop.index].color = (val, val, val, 1.0)
    return values


def create_loft_mesh(name, profiles, mat, cap_bottom=True, cap_top=True, subdiv=1, n_verts=24):
    """
    Create an organic sculpted mesh by lofting a list of cross-section rings.
    Each profile is a tuple: (z, rx, ry, offset_y, sharpness_list_or_None)
    where rx = half-width (X), ry = half-depth (Y), offset_y = Y center shift.
    Optional 5th element: dict with 'front_flat', 'back_curve', 'pinch_x', 'n_verts', 'tilt_x'.
    """
    bm = bmesh.new()
    rings = []

    for prof in profiles:
        z, rx, ry, oy = prof[0], prof[1], prof[2], prof[3]
        opts = prof[4] if len(prof) > 4 and prof[4] else {}
        ox = opts.get("ox", 0.0)
        tilt_x = opts.get("tilt_x", 0.0)  # radians around X
        fold_amp = opts.get("fold_amp", 0.0)
        fold_freq = opts.get("fold_freq", 6)
        chest_sculpt = opts.get("chest_sculpt", 0.0)
        thigh_sculpt = opts.get("thigh_sculpt", 0.0)

        ring = []
        for i in range(n_verts):
            ang = 2.0 * math.pi * i / n_verts
            ca = math.cos(ang)
            sa = math.sin(ang)

            # Superellipse shaping for realistic anatomical cross-sections
            # (slightly squarer torso/hips, rounder limbs)
            sq = opts.get("squareness", 0.0)
            if sq > 0.0:
                p = 2.0 + sq * 1.4
                x = math.copysign(abs(ca) ** (2.0 / p), ca) * rx
                y = math.copysign(abs(sa) ** (2.0 / p), sa) * ry
            else:
                x = ca * rx
                y = sa * ry

            # Anatomical chest pectoral/spine groove sculpting (-Y is front)
            if chest_sculpt != 0.0:
                if y < 0:
                    # Pectoral fullness on left/right, slight sternum dip at x=0
                    pec = math.exp(-((abs(x) - rx * 0.45) ** 2) / (2.0 * (rx * 0.35) ** 2))
                    y -= chest_sculpt * pec * abs(sa)
                else:
                    # Spine groove at x=0 on back
                    spine_dip = math.exp(-(x ** 2) / (2.0 * (rx * 0.18) ** 2))
                    y -= chest_sculpt * 0.65 * spine_dip * abs(sa)

            # Subtle cloth folds
            if fold_amp > 0.0:
                r_scale = 1.0 + fold_amp * math.sin(ang * fold_freq + z * 18.0)
                x *= r_scale
                y *= r_scale

            # Slight forward/back tilt
            dz = y * math.sin(tilt_x)
            dy = y * math.cos(tilt_x)

            v = bm.verts.new((ox + x, oy + dy, z + dz))
            ring.append(v)
        rings.append(ring)

    bm.verts.ensure_lookup_table()
    for r_idx in range(len(rings) - 1):
        r0 = rings[r_idx]
        r1 = rings[r_idx + 1]
        for i in range(n_verts):
            j = (i + 1) % n_verts
            bm.faces.new((r0[i], r0[j], r1[j], r1[i]))

    if cap_bottom and len(rings) > 0:
        bm.faces.new(list(reversed(rings[0])))
    if cap_top and len(rings) > 0:
        bm.faces.new(rings[-1])

    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)

    mesh = bpy.data.meshes.new(name)
    bm.to_mesh(mesh)
    bm.free()

    obj = bpy.data.objects.new(name, mesh)
    bpy.context.collection.objects.link(obj)
    obj.data.materials.append(mat)
    for f in obj.data.polygons:
        f.use_smooth = True

    if subdiv > 0:
        mod = obj.modifiers.new("Subsurf", "SUBSURF")
        mod.levels = subdiv
        mod.render_levels = subdiv
        bpy.context.view_layer.objects.active = obj
        bpy.ops.object.modifier_apply(modifier=mod.name)

    return obj


def create_bevel_box(name, center, size, mat, bevel_width=0.012, segments=3, rot_deg=(0, 0, 0)):
    bm = bmesh.new()
    bmesh.ops.create_cube(bm, size=1.0)
    bmesh.ops.scale(bm, vec=size, verts=bm.verts)
    bmesh.ops.bevel(
        bm,
        geom=bm.edges[:],
        offset=bevel_width,
        segments=segments,
        profile=0.5,
        affect="EDGES",
        clamp_overlap=True,
    )
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    mesh = bpy.data.meshes.new(name)
    bm.to_mesh(mesh)
    bm.free()

    obj = bpy.data.objects.new(name, mesh)
    bpy.context.collection.objects.link(obj)
    obj.location = center
    obj.rotation_euler = tuple(math.radians(a) for a in rot_deg)
    obj.data.materials.append(mat)
    for f in obj.data.polygons:
        f.use_smooth = True
    return obj



def build_torso_and_pelvis(mat_uniform):
    # Anatomical torso from lower pelvis (Z=0.80) up to base of neck (Z=1.43)
    profiles = [
        (0.81, 0.125, 0.088, 0.005, {"squareness": 0.4}),   # crotch/pelvis base
        (0.87, 0.152, 0.105, 0.002, {"squareness": 0.45}),  # glutes/hips
        (0.95, 0.156, 0.108, 0.000, {"squareness": 0.45}),  # hip joint level
        (1.03, 0.146, 0.102, 0.000, {"squareness": 0.35, "fold_amp": 0.028}),  # belt/waist
        (1.10, 0.148, 0.105, -0.004, {"squareness": 0.35, "fold_amp": 0.026}), # lower ribs
        (1.20, 0.165, 0.116, -0.006, {"squareness": 0.4, "chest_sculpt": 0.012, "fold_amp": 0.014}),  # mid chest
        (1.30, 0.180, 0.118, -0.008, {"squareness": 0.45, "chest_sculpt": 0.016}), # upper chest/lats
        (1.38, 0.168, 0.104, -0.004, {"squareness": 0.35, "fold_amp": 0.020}), # shoulder/clavicle line
        (1.425, 0.095, 0.080, 0.004, {"squareness": 0.1}),  # trapezius / collar base
        (1.445, 0.068, 0.065, 0.006, {"squareness": 0.0}),  # collar opening
    ]
    return create_loft_mesh("Torso", profiles, mat_uniform, subdiv=1)


def build_leg(side_sign, mat_uniform):
    # side_sign: -1 for left (-X), +1 for right (+X)
    ox = side_sign * 0.135
    # Thigh + Knee + Calf from hip (Z=0.95) down to boot cuff (Z=0.12)
    profiles = [
        (0.96, 0.092, 0.094, 0.000, {"ox": ox * 0.92, "squareness": 0.1}),  # hip socket overlap
        (0.88, 0.090, 0.092, -0.003, {"ox": ox * 0.97, "fold_amp": 0.026}), # upper thigh
        (0.76, 0.083, 0.086, -0.006, {"ox": ox, "fold_amp": 0.024}),        # mid thigh (quads)
        (0.62, 0.072, 0.075, -0.004, {"ox": ox, "fold_amp": 0.028}),        # lower thigh
        (0.52, 0.064, 0.068, 0.000, {"ox": ox, "fold_amp": 0.022}),       # above knee
        (0.49, 0.062, 0.066, 0.002, {"ox": ox}),                            # knee joint
        (0.42, 0.066, 0.072, 0.010, {"ox": ox, "fold_amp": 0.020}),        # upper calf (gastrocnemius)
        (0.32, 0.062, 0.068, 0.012, {"ox": ox, "fold_amp": 0.024}),         # mid calf
        (0.20, 0.052, 0.056, 0.006, {"ox": ox, "fold_amp": 0.026}),         # lower shin
        (0.11, 0.048, 0.050, 0.002, {"ox": ox}),                            # tucked into boot
    ]
    name = "Leg_R" if side_sign > 0 else "Leg_L"
    return create_loft_mesh(name, profiles, mat_uniform, subdiv=1)


def build_boot(side_sign, mat_boot):
    ox = side_sign * 0.135
    parts = []
    # Padded ankle collar wrapping pant leg
    collar_profiles = [
        (0.145, 0.056, 0.058, 0.002, {"ox": ox}),
        (0.110, 0.058, 0.062, 0.000, {"ox": ox}),
        (0.075, 0.057, 0.066, -0.004, {"ox": ox}),
        (0.045, 0.058, 0.076, -0.014, {"ox": ox}),
    ]
    parts.append(create_loft_mesh(f"BootCollar_{side_sign}", collar_profiles, mat_boot, subdiv=1))

    # Sculpted boot upper + toe box (foot extends forward toward -Y)
    # Using a loft along -Y from heel (y=+0.085) to toe (y=-0.185)
    bm = bmesh.new()
    n_verts = 20
    # (y, half_width_x, height_z, center_z)
    foot_slices = [
        (0.088, 0.042, 0.032, 0.042),   # heel counter
        (0.050, 0.050, 0.042, 0.046),   # rear arch
        (0.000, 0.052, 0.044, 0.046),   # instep
        (-0.065, 0.053, 0.035, 0.036),  # vamp
        (-0.125, 0.051, 0.028, 0.030),  # ball of foot
        (-0.170, 0.042, 0.022, 0.024),  # toe cap
        (-0.188, 0.024, 0.014, 0.018),  # toe tip
    ]
    rings = []
    for y, hx, hz, cz in foot_slices:
        ring = []
        for i in range(n_verts):
            ang = 2.0 * math.pi * i / n_verts
            ca = math.cos(ang)
            sa = math.sin(ang)
            x = ca * hx
            # Flatten the bottom of the boot sole
            z = cz + (sa * hz if sa >= 0 else sa * hz * 0.55)
            ring.append(bm.verts.new((ox + x, y, z)))
        rings.append(ring)

    bm.verts.ensure_lookup_table()
    for r_idx in range(len(rings) - 1):
        r0, r1 = rings[r_idx], rings[r_idx + 1]
        for i in range(n_verts):
            j = (i + 1) % n_verts
            bm.faces.new((r0[i], r1[i], r1[j], r0[j]))
    bm.faces.new(rings[0])
    bm.faces.new(list(reversed(rings[-1])))
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)

    mesh = bpy.data.meshes.new(f"BootBody_{side_sign}")
    bm.to_mesh(mesh)
    bm.free()
    boot_obj = bpy.data.objects.new(f"BootBody_{side_sign}", mesh)
    bpy.context.collection.objects.link(boot_obj)
    boot_obj.data.materials.append(mat_boot)
    for f in boot_obj.data.polygons:
        f.use_smooth = True
    parts.append(boot_obj)

    # Rubber outsole + heel block (tucked cleanly under the sculpted boot upper)
    parts.append(create_bevel_box(f"BootSole_{side_sign}", (ox, -0.048, 0.011), (0.092, 0.260, 0.020), mat_boot, 0.008, 3))
    parts.append(create_bevel_box(f"BootHeel_{side_sign}", (ox, 0.044, 0.016), (0.088, 0.072, 0.024), mat_boot, 0.007, 2))
    return parts



# =============================================================================
# 外观升级辅助：顶点色染色、曲线面板、扫掠带、管、眼球 / 眼睑
# =============================================================================

BONE_NAMES = ["pelvis", "spine", "head", "thigh_l", "thigh_r", "shin_l", "shin_r"]
ARM_BONE_NAMES = ["upper_arm_l", "forearm_l", "hand_l", "upper_arm_r", "forearm_r", "hand_r"]
BODY_BONE_NAMES = BONE_NAMES + ARM_BONE_NAMES


def _smoothstep(e0, e1, x):
    t = max(0.0, min(1.0, (x - e0) / (e1 - e0)))
    return t * t * (3.0 - 2.0 * t)


def _ensure_tint_layer(obj, tint=None):
    """每个部件都带一层 Tint（最终烘进 Col）：同一材质（MatSkin/MatGear）下
    眼球虹膜、眉毛、嘴唇、织带明暗靠顶点色区分，不增加运行时材质分支。"""
    mesh = obj.data
    attr = mesh.color_attributes.get("Tint")
    if attr is None:
        attr = mesh.color_attributes.new(name="Tint", type="FLOAT_COLOR", domain="CORNER")
    if tint is not None:
        for i in range(len(mesh.loops)):
            attr.data[i].color = (tint[0], tint[1], tint[2], 1.0)
    return attr


def _apply_modifier(obj, mod):
    bpy.ops.object.select_all(action="DESELECT")
    obj.select_set(True)
    bpy.context.view_layer.objects.active = obj
    bpy.ops.object.modifier_apply(modifier=mod.name)


def create_ellipsoid(name, center, radii, mat, segs=18, rings=12, rot_deg=(0.0, 0.0, 0.0)):
    bm = bmesh.new()
    bmesh.ops.create_uvsphere(bm, u_segments=segs, v_segments=rings, radius=1.0)
    rot = Euler(tuple(math.radians(a) for a in rot_deg), "XYZ").to_matrix().to_4x4()
    m4 = Matrix.Translation(Vector(center)) @ rot @ Matrix.Diagonal((radii[0], radii[1], radii[2], 1.0))
    bmesh.ops.transform(bm, matrix=m4, verts=bm.verts)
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


def create_tube(name, points, radius, mat, sides=6, end_radius=None, cap=True):
    pts = [Vector(p) for p in points]
    n = len(pts)
    bm = bmesh.new()
    rings = []
    for i, p in enumerate(pts):
        if i == 0:
            t = (pts[1] - pts[0]).normalized()
        elif i == n - 1:
            t = (pts[-1] - pts[-2]).normalized()
        else:
            t = (pts[i + 1] - pts[i - 1]).normalized()
        ref = Vector((0.0, 0.0, 1.0)) if abs(t.z) < 0.92 else Vector((0.0, 1.0, 0.0))
        n1 = t.cross(ref).normalized()
        n2 = t.cross(n1).normalized()
        r = radius if end_radius is None else radius + (end_radius - radius) * (i / float(n - 1))
        ring = []
        for k in range(sides):
            a = 2.0 * math.pi * k / sides
            ring.append(bm.verts.new(p + n1 * math.cos(a) * r + n2 * math.sin(a) * r))
        rings.append(ring)
    for i in range(n - 1):
        for k in range(sides):
            bm.faces.new((rings[i][k], rings[i][(k + 1) % sides], rings[i + 1][(k + 1) % sides], rings[i + 1][k]))
    if cap:
        bm.faces.new(list(reversed(rings[0])))
        bm.faces.new(rings[-1])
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


def create_curved_panel(name, x_half, z0, z1, y_fn, thickness, mat, nx=16, nz=8, trim=0.0, flip=False):
    """贴着躯干弧度的布面/硬板：x 向分格，y 由 y_fn(x,z) 给出，Solidify 出厚度。
    trim>0 时外上角下切，做出防弹插板包的 shooter's cut。"""
    bm = bmesh.new()
    grid = []
    for i in range(nx + 1):
        x = -x_half + 2.0 * x_half * i / nx
        zt = z1 - trim * max(0.0, abs(x) - x_half * 0.48)
        col = []
        for j in range(nz + 1):
            z = z0 + (zt - z0) * j / nz
            col.append(bm.verts.new((x, y_fn(x, z), z)))
        grid.append(col)
    for i in range(nx):
        for j in range(nz):
            bm.faces.new((grid[i][j], grid[i + 1][j], grid[i + 1][j + 1], grid[i][j + 1]))
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    if flip:
        bmesh.ops.reverse_faces(bm, faces=bm.faces)
    mesh = bpy.data.meshes.new(name)
    bm.to_mesh(mesh)
    bm.free()
    obj = bpy.data.objects.new(name, mesh)
    bpy.context.collection.objects.link(obj)
    obj.data.materials.append(mat)
    if thickness > 0.0:
        mod = obj.modifiers.new("Solidify", "SOLIDIFY")
        mod.thickness = thickness
        mod.offset = -1.0
        mod.use_even_offset = True
        _apply_modifier(obj, mod)
    for f in obj.data.polygons:
        f.use_smooth = True
    return obj


def create_strap_x(name, pts_yz, x, width, thickness, mat):
    """在 X=const 的 YZ 平面里沿折线扫出矩形截面织带（肩带、绑带）。"""
    n = len(pts_yz)
    bm = bmesh.new()
    rings = []
    for i in range(n):
        if i == 0:
            ty, tz = pts_yz[1][0] - pts_yz[0][0], pts_yz[1][1] - pts_yz[0][1]
        elif i == n - 1:
            ty, tz = pts_yz[-1][0] - pts_yz[-2][0], pts_yz[-1][1] - pts_yz[-2][1]
        else:
            ty, tz = pts_yz[i + 1][0] - pts_yz[i - 1][0], pts_yz[i + 1][1] - pts_yz[i - 1][1]
        ln = math.hypot(ty, tz) or 1.0
        ty, tz = ty / ln, tz / ln
        ny, nz = -tz, ty
        py, pz = pts_yz[i][0], pts_yz[i][1]
        hw, ht = width * 0.5, thickness * 0.5
        corners = [(x - hw, py - ny * ht, pz - nz * ht), (x + hw, py - ny * ht, pz - nz * ht),
                   (x + hw, py + ny * ht, pz + nz * ht), (x - hw, py + ny * ht, pz + nz * ht)]
        rings.append([bm.verts.new(c) for c in corners])
    for i in range(n - 1):
        for k in range(4):
            bm.faces.new((rings[i][k], rings[i][(k + 1) % 4], rings[i + 1][(k + 1) % 4], rings[i + 1][k]))
    bm.faces.new(list(reversed(rings[0])))
    bm.faces.new(rings[-1])
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    mesh = bpy.data.meshes.new(name)
    bm.to_mesh(mesh)
    bm.free()
    obj = bpy.data.objects.new(name, mesh)
    bpy.context.collection.objects.link(obj)
    obj.data.materials.append(mat)
    return obj


def create_eyeball(name, center, r, mat, sclera=(0.74, 0.72, 0.69), iris=(0.19, 0.15, 0.12), pupil=(0.012, 0.012, 0.016)):
    """真实眼球：朝 -Y（烘焙前前方）的虹膜/瞳孔/角膜环用顶点色分区。"""
    obj = create_ellipsoid(name, center, (r, r * 0.90, r * 0.94), mat, segs=24, rings=14, rot_deg=(-4.0, 0.0, 0.0))
    mesh = obj.data
    attr = _ensure_tint_layer(obj)
    for loop in mesh.loops:
        v = mesh.vertices[loop.vertex_index].co
        d = Vector(((v.x - center[0]) / r, (v.y - center[1]) / (r * 0.90), (v.z - center[2]) / (r * 0.94)))
        if d.length < 1e-9:
            col = sclera
        else:
            d.normalize()
            c = max(-1.0, min(1.0, -d.y))
            if c > 0.955:
                col = pupil
            elif c > 0.84:
                col = iris
            elif c > 0.815:
                col = (iris[0] * 0.50, iris[1] * 0.50, iris[2] * 0.50)
            elif c > 0.80:
                col = (0.88, 0.86, 0.83)
            else:
                col = (0.80, 0.78, 0.75)
        attr.data[loop.index].color = (col[0], col[1], col[2], 1.0)
    return obj


def create_eyelid(name, center, radii, mat, upper=True, tilt_x=0.0):
    """截取球冠做成上下眼睑壳：上睑保持 lash line 遮住眼球上缘，下睑托住下缘。"""
    bm = bmesh.new()
    bmesh.ops.create_uvsphere(bm, u_segments=22, v_segments=14, radius=1.0)
    doomed = []
    for v in bm.verts:
        if upper and v.co.z < 0.32:
            doomed.append(v)
        elif (not upper) and v.co.z > -0.36:
            doomed.append(v)
    bmesh.ops.delete(bm, geom=doomed, context="VERTS")
    rot = Euler((math.radians(tilt_x), 0.0, 0.0), "XYZ").to_matrix().to_4x4()
    m4 = Matrix.Translation(Vector(center)) @ rot @ Matrix.Diagonal((radii[0], radii[1], radii[2], 1.0))
    bmesh.ops.transform(bm, matrix=m4, verts=bm.verts)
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


def assign_part_weights(obj, rule):
    """按部件语义写顶点组（join 前），替代旧的纯 z/x 分段：头盔/护目镜/耳机壳
    100% 跟 head，胸挂跟 spine，腿甲按左右腿的髋/膝混合。"""
    world = obj.matrix_world
    groups = {}
    for name in BONE_NAMES:
        groups[name] = obj.vertex_groups.get(name) or obj.vertex_groups.new(name=name)
    for v in obj.data.vertices:
        co = world @ v.co
        z = co.z
        w = {k: 0.0 for k in BONE_NAMES}
        if rule == "head":
            w["head"] = 1.0
        elif rule == "spine":
            w["spine"] = 1.0
        elif rule == "pelvis":
            w["pelvis"] = 1.0
        elif rule == "neck":
            t = _smoothstep(1.452, 1.525, z)
            w["head"] = t
            w["spine"] = 1.0 - t
        elif rule in ("leg_l", "leg_r"):
            suffix = rule[-1]
            t_hip = _smoothstep(0.86, 0.955, z)
            t_knee = _smoothstep(0.445, 0.545, z)
            w["pelvis"] = t_hip
            w["thigh_" + suffix] = (1.0 - t_hip) * t_knee
            w["shin_" + suffix] = (1.0 - t_hip) * (1.0 - t_knee)
        elif rule in ("boot_l", "boot_r"):
            w["shin_" + rule[-1]] = 1.0
        elif rule == "carrier":
            t = _smoothstep(1.0, 1.11, z)
            w["spine"] = t
            w["pelvis"] = 1.0 - t
        else:  # torso / uniform
            t = _smoothstep(1.0, 1.13, z)
            w["spine"] = t
            w["pelvis"] = 1.0 - t
        total = sum(w.values()) or 1.0
        for name, weight in w.items():
            if weight > 0.0005:
                groups[name].add([v.index], weight / total, "REPLACE")


def build_boot_details(side_sign, mat_boot, mat_gear):
    """靴子细节：人字形底纹、鞋带、包头。单位与 build_boot 一致（前=-Y）。"""
    parts = []
    ox = side_sign * 0.135
    for k in range(4):
        parts.append(create_bevel_box("BootLug_%d_%d" % (int(side_sign), k),
                                      (ox, -0.170 + k * 0.055, 0.006), (0.086, 0.024, 0.012), mat_boot, 0.004, 1))
    for k, (yy, zz) in enumerate(((-0.025, 0.083), (-0.050, 0.076), (-0.075, 0.068), (-0.100, 0.056))):
        pts = [(ox - 0.034, yy, zz - 0.004), (ox, yy - 0.006, zz + 0.004), (ox + 0.034, yy, zz - 0.004)]
        parts.append(create_tube("BootLace_%d_%d" % (int(side_sign), k), pts, 0.0028, mat_gear, sides=5))
    parts.append(create_ellipsoid("BootToeCap_%d" % int(side_sign), (ox, -0.150, 0.030), (0.043, 0.040, 0.027), mat_boot, segs=16, rings=8))
    return parts


def build_head_and_helmet(mat_gear, mat_goggle, mat_metal, mat_uniform):
    """头部 v3（邮件返工方向）：全包覆战术护目镜真正罩住眼部 + 硬壳下脸呼吸面罩。
    没有裸露眼球/皮肤；保留高切 FAST 盔、耳罩、颈巾接口与颅面轮廓。"""
    parts = []

    def add(obj, rule="head", tint=None):
        obj["ts_rule"] = rule
        if tint is not None:
            _ensure_tint_layer(obj, tint)
        parts.append(obj)
        return obj

    # ---- flame-retardant balaclava hood over skull + neck ----------------
    hood_profiles = [
        (1.415, 0.062, 0.060, 0.004, {}),
        (1.455, 0.057, 0.058, 0.004, {"fold_amp": 0.012, "fold_freq": 7}),
        (1.490, 0.053, 0.058, 0.000, {"fold_amp": 0.020, "fold_freq": 6}),
        (1.512, 0.056, 0.068, -0.004, {}),
        (1.535, 0.070, 0.080, -0.008, {"squareness": 0.12}),
        (1.570, 0.080, 0.090, -0.006, {"squareness": 0.14}),
        (1.605, 0.083, 0.094, -0.003, {"squareness": 0.10}),
        (1.640, 0.084, 0.095, 0.000, {"squareness": 0.08}),
        (1.688, 0.080, 0.089, 0.003, {}),
        (1.720, 0.058, 0.065, 0.005, {}),
        (1.735, 0.022, 0.026, 0.005, {}),
    ]
    add(create_loft_mesh("BalaclavaHood", hood_profiles, mat_uniform, subdiv=1), rule="neck", tint=(0.60, 0.60, 0.58))

    # fabric crown seam (centre panel seam over the hood)
    add(create_tube("BalaclavaCrownSeam",
                    [(0.0, -0.096, 1.672), (0.0, -0.087, 1.700), (0.0, -0.048, 1.731), (0.0, 0.008, 1.738),
                     (0.0, 0.058, 1.712), (0.0, 0.083, 1.668)], 0.0018, mat_uniform, sides=5),
        tint=(0.42, 0.42, 0.40))

    # ---- ear-pro cups both sides -----------------------------------------
    for sgn in (-1.0, 1.0):
        add(create_ellipsoid("EarPro_%d" % int(sgn), (sgn * 0.089, 0.040, 1.612), (0.024, 0.030, 0.039), mat_gear, segs=18, rings=12), tint=(0.70, 0.70, 0.68))
        add(create_ellipsoid("EarProCap_%d" % int(sgn), (sgn * 0.107, 0.040, 1.612), (0.009, 0.022, 0.029), mat_gear, segs=14, rings=10), tint=(0.52, 0.52, 0.50))
        add(create_bevel_box("EarProBolt_%d" % int(sgn), (sgn * 0.116, 0.040, 1.612), (0.008, 0.016, 0.018), mat_metal, 0.003, 2), tint=(0.70, 0.70, 0.70))

    # ---- FAST high-cut helmet: angle-dependent rim ------------------------
    def helmet_rim(th):
        sn = math.sin(th)
        return 1.672 - 0.022 * sn - 0.038 * sn * sn - 0.010 * sn

    nseg, nring = 44, 12
    tx, ty, top_z = 0.1125, 0.1215, 1.766
    bm = bmesh.new()
    rings = []
    for j in range(nring):
        t = (j / float(nring - 1)) ** 0.9
        rs = max(0.035, math.cos(min(1.0, t) * math.pi * 0.5) ** 0.60)
        ring = []
        for i in range(nseg):
            th = 2.0 * math.pi * i / nseg
            zb = helmet_rim(th)
            z = zb + (top_z - zb) * t
            ring.append(bm.verts.new((tx * rs * math.cos(th), 0.003 + ty * rs * math.sin(th), z)))
        rings.append(ring)
    for j in range(nring - 1):
        for i in range(nseg):
            k = (i + 1) % nseg
            bm.faces.new((rings[j][i], rings[j][k], rings[j + 1][k], rings[j + 1][i]))
    bm.faces.new(rings[-1])
    lip = []
    for i in range(nseg):
        v = rings[0][i].co
        lip.append(bm.verts.new((v.x * 0.93, 0.003 + (v.y - 0.003) * 0.93, v.z - 0.009)))
    for i in range(nseg):
        k = (i + 1) % nseg
        bm.faces.new((rings[0][k], rings[0][i], lip[i], lip[k]))
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    hmesh = bpy.data.meshes.new("HelmetShell")
    bm.to_mesh(hmesh)
    bm.free()
    helmet = bpy.data.objects.new("HelmetShell", hmesh)
    bpy.context.collection.objects.link(helmet)
    helmet.data.materials.append(mat_gear)
    for f in helmet.data.polygons:
        f.use_smooth = True
    add(helmet, tint=(0.88, 0.88, 0.85))

    # helmet hardware: NVG shroud, ARC rails, bungees, rear counterweight
    add(create_bevel_box("HelmetNVGShroud", (0.0, -0.038, 1.754), (0.026, 0.016, 0.020), mat_metal, 0.004, 2, (-50.0, 0.0, 0.0)))
    for sgn in (-1.0, 1.0):
        add(create_bevel_box("HelmetRail_%d" % int(sgn), (sgn * 0.113, -0.006, 1.672), (0.014, 0.100, 0.016), mat_gear, 0.005, 2), tint=(0.66, 0.66, 0.64))
        add(create_tube("HelmetBungee_%d" % int(sgn), [(sgn * 0.110, -0.030, 1.688), (sgn * 0.100, -0.054, 1.714), (sgn * 0.064, -0.076, 1.740), (sgn * 0.030, -0.080, 1.755)], 0.0028, mat_gear, sides=5), tint=(0.50, 0.50, 0.48))
        # fabric helmet cover edge stitching along the rim
        seam_pts = []
        for t in range(9):
            th = sgn * (0.30 + 0.62 * t / 8.0)
            zb = helmet_rim(th) + 0.014
            seam_pts.append((tx * 1.004 * math.cos(th), 0.003 + ty * 1.004 * math.sin(th), zb))
        add(create_tube("HelmetCoverSeam_%d" % int(sgn), seam_pts, 0.0020, mat_gear, sides=5), tint=(0.55, 0.55, 0.53))
    add(create_bevel_box("HelmetCounterweight", (0.0, 0.108, 1.614), (0.086, 0.030, 0.048), mat_gear, 0.012, 2, (10.0, 0.0, 0.0)), tint=(0.82, 0.82, 0.80))
    add(create_bevel_box("HelmetVelcroPatch", (0.0, 0.088, 1.704), (0.060, 0.020, 0.034), mat_gear, 0.006, 2, (34.0, 0.0, 0.0)), tint=(0.56, 0.56, 0.54))

    # ---- full-wrap tactical goggles worn over the eyes -------------------
    zc, RX, RY, thmax = 1.633, 0.099, 0.113, 1.30
    nx, nzrow = 19, 5

    def g_y(th, v):
        return 0.004 - RY * math.cos(th) - 0.0045 * math.sin(math.pi * v)

    def g_z(th, v):
        hh = 0.0225 - 0.0075 * (abs(th) / thmax) ** 2
        bot = zc - hh + 0.0075 * math.exp(-(th / 0.17) ** 2)
        top = zc + hh
        return bot + (top - bot) * v

    lbm = bmesh.new()
    lg = []
    for j in range(nzrow):
        v = j / float(nzrow - 1)
        row = []
        for i in range(nx):
            th = -thmax + 2.0 * thmax * i / float(nx - 1)
            row.append(lbm.verts.new((RX * math.sin(th), g_y(th, v), g_z(th, v))))
        lg.append(row)
    for j in range(nzrow - 1):
        for i in range(nx - 1):
            lbm.faces.new((lg[j][i], lg[j][i + 1], lg[j + 1][i + 1], lg[j + 1][i]))
    lmesh = bpy.data.meshes.new("GoggleLens")
    lbm.to_mesh(lmesh)
    lbm.free()
    lens = bpy.data.objects.new("GoggleLens", lmesh)
    bpy.context.collection.objects.link(lens)
    lens.data.materials.append(mat_goggle)
    for f in lens.data.polygons:
        f.use_smooth = True
    # smoked gradient: cold reflect near the top, deep navy at the bottom
    _ensure_tint_layer(lens)
    tint_layer = lens.data.color_attributes["Tint"]
    for poly in lens.data.polygons:
        for li in poly.loop_indices:
            vtx = lens.data.vertices[lens.data.loops[li].vertex_index]
            t = (vtx.co.z - (zc - 0.024)) / 0.048
            t = max(0.0, min(1.0, t))
            tint_layer.data[li].color = (0.34 + 0.46 * t, 0.44 + 0.40 * t, 0.52 + 0.34 * t, 1.0)
    add(lens)

    # lens frame: top and bottom rails + side arms
    top_pts, bot_pts = [], []
    for i in range(21):
        th = -thmax + 2.0 * thmax * i / 20.0
        top_pts.append((RX * math.sin(th), g_y(th, 1.0) + 0.003, g_z(th, 1.0) + 0.003))
        bot_pts.append((RX * math.sin(th), g_y(th, 0.0) + 0.002, g_z(th, 0.0) - 0.003))
    add(create_tube("GoggleFrameTop", top_pts, 0.0058, mat_gear, sides=8), tint=(0.56, 0.56, 0.54))
    add(create_tube("GoggleFrameBottom", bot_pts, 0.0052, mat_gear, sides=8), tint=(0.56, 0.56, 0.54))
    for sgn in (-1.0, 1.0):
        side_pts = [(sgn * RX * math.sin(thmax), g_y(sgn * thmax, b) + 0.003, g_z(sgn * thmax, b)) for b in (0.0, 0.25, 0.5, 0.75, 1.0)]
        add(create_tube("GoggleFrameSide_%d" % int(sgn), side_pts, 0.0056, mat_gear, sides=8), tint=(0.56, 0.56, 0.54))
        # strap lug / hinge block at temple
        add(create_bevel_box("GoggleHinge_%d" % int(sgn), (sgn * 0.0975, -0.030, zc), (0.016, 0.026, 0.030), mat_metal, 0.004, 2, (0.0, 0.0, sgn * -22.0)), tint=(0.66, 0.66, 0.66))
        # elastic head band around the back of the skull
        add(create_tube("GoggleBand_%d" % int(sgn),
                        [(sgn * 0.101, -0.026, zc + 0.001), (sgn * 0.1095, 0.010, zc + 0.002), (sgn * 0.104, 0.055, zc - 0.001),
                         (sgn * 0.078, 0.090, zc - 0.006), (sgn * 0.036, 0.105, zc - 0.010), (0.0, 0.108, zc - 0.011)],
                        0.0064, mat_gear, sides=7), tint=(0.42, 0.42, 0.40))
        add(create_bevel_box("GoggleBandKeeper_%d" % int(sgn), (sgn * 0.086, -0.057, zc + 0.001), (0.018, 0.022, 0.017), mat_gear, 0.004, 2, (0.0, 0.0, sgn * 16.0)), tint=(0.36, 0.36, 0.34))
    # nose bridge pad hidden behind the mask top
    add(create_ellipsoid("GoggleNoseBridge", (0.0, -0.101, 1.621), (0.020, 0.010, 0.011), mat_gear, segs=14, rings=8), tint=(0.36, 0.36, 0.34))

    # ---- hard-shell lower-face respirator mask --------------------------
    # oy held at -0.025 so the ellipse front reaches the sculpted nose/lip/chin line
    mask_specs = [
        (1.505, 0.020, 0.043), (1.518, 0.034, 0.056), (1.532, 0.048, 0.064),
        (1.550, 0.058, 0.071), (1.575, 0.065, 0.077), (1.600, 0.068, 0.083),
        (1.625, 0.061, 0.084), (1.643, 0.044, 0.079), (1.655, 0.030, 0.073),
    ]
    MOY = -0.025
    mask_profiles = [(z, rx, ry, MOY, {}) for (z, rx, ry) in mask_specs]
    add(create_loft_mesh("RespiratorMask", mask_profiles, mat_gear, subdiv=1, n_verts=24), tint=(0.86, 0.86, 0.83))

    def mask_ry(z, x):
        for k in range(len(mask_specs) - 1):
            z0, rx0, ry0 = mask_specs[k]
            z1, rx1, ry1 = mask_specs[k + 1]
            if z0 <= z <= z1:
                t = (z - z0) / (z1 - z0)
                rx = rx0 + (rx1 - rx0) * t
                ry = ry0 + (ry1 - ry0) * t
                xx = min(abs(x), rx * 0.985)
                return MOY - ry * math.sqrt(1.0 - (xx / rx) ** 2)
        return -0.07

    # central respirator seam following nose bridge -> chin
    ridge = []
    for z in (1.653, 1.641, 1.627, 1.612, 1.598, 1.586, 1.573, 1.558, 1.540, 1.523, 1.510):
        ridge.append((0.0, mask_ry(z, 0.0) - 0.0012, z))
    add(create_tube("MaskCenterRidge", ridge, 0.0022, mat_gear, sides=6), tint=(0.56, 0.56, 0.54))
    # left / right panel seams
    for sgn in (-1.0, 1.0):
        seam = []
        for z in (1.648, 1.632, 1.612, 1.592, 1.572, 1.552, 1.534, 1.520):
            xr = 0.62
            for k in range(len(mask_specs) - 1):
                if mask_specs[k][0] <= z <= mask_specs[k + 1][0]:
                    t = (z - mask_specs[k][0]) / (mask_specs[k + 1][0] - mask_specs[k][0])
                    rx = mask_specs[k][1] + (mask_specs[k + 1][1] - mask_specs[k][1]) * t
                    break
            seam.append((sgn * rx * xr, mask_ry(z, rx * xr) - 0.0012, z))
        add(create_tube("MaskPanelSeam_%d" % int(sgn), seam, 0.0019, mat_gear, sides=5), tint=(0.58, 0.58, 0.56))

    # exhalation valve ports with guard bars
    for sgn in (-1.0, 1.0):
        vx, vz = sgn * 0.030, 1.566
        vy = mask_ry(vz, vx)
        add(create_ellipsoid("MaskValve_%d" % int(sgn), (vx, vy - 0.002, vz), (0.0155, 0.0060, 0.0125), mat_gear, segs=16, rings=8), tint=(0.46, 0.46, 0.44))
        ringpts = [(vx + 0.0150 * math.cos(a), vy - 0.0062, vz + 0.0122 * math.sin(a)) for a in [2.0 * math.pi * k / 14 for k in range(15)]]
        add(create_tube("MaskValveRing_%d" % int(sgn), ringpts, 0.0028, mat_metal, sides=6), tint=(0.72, 0.72, 0.72))
        for dz in (-0.005, 0.0, 0.005):
            add(create_bevel_box("MaskValveBar_%d_%d" % (int(sgn), int(dz * 1000)), (vx, vy - 0.0085, vz + dz), (0.021, 0.0035, 0.0022), mat_metal, 0.0009, 1), tint=(0.42, 0.42, 0.42))
        # mask retention strap to the ear cup
        add(create_tube("MaskStrap_%d" % int(sgn), [(sgn * 0.060, -0.050, 1.600), (sgn * 0.079, -0.026, 1.600), (sgn * 0.090, 0.010, 1.606), (sgn * 0.096, 0.034, 1.612)], 0.0046, mat_gear, sides=6), tint=(0.44, 0.44, 0.42))
        add(create_bevel_box("MaskStrapClip_%d" % int(sgn), (sgn * 0.069, -0.043, 1.600), (0.014, 0.014, 0.024), mat_metal, 0.0035, 2, (0.0, 0.0, sgn * 35.0)), tint=(0.62, 0.62, 0.62))

    # short flexible comms boom from left ear cup to the mask side (no skin contact)
    add(create_tube("HeadsetBoom", [(-0.090, 0.020, 1.598), (-0.086, -0.008, 1.588), (-0.076, -0.038, 1.582), (-0.062, -0.058, 1.580)], 0.0026, mat_gear, sides=5), tint=(0.42, 0.42, 0.40))
    add(create_ellipsoid("HeadsetMic", (-0.056, -0.066, 1.580), (0.0060, 0.0080, 0.0065), mat_gear, segs=12, rings=8), tint=(0.36, 0.36, 0.34))

    return parts


def build_tactical_gear(mat_gear, mat_metal, mat_uniform):
    """防弹衣 v2：弧面前后板（shooter's cut）、PALS 织带、肩带/扣具、侧围+侧包、
    弹匣袋（翻盖+弹力绳+拉片）、电台/天线/线、弧形背包+压缩带、腰带、腿挂、护膝。"""
    parts = []

    def add(obj, rule="spine", tint=None):
        obj["ts_rule"] = rule
        if tint is not None:
            _ensure_tint_layer(obj, tint)
        parts.append(obj)
        return obj

    def tint_of(shade):
        return (shade, shade, shade)

    def y_front(x, z):
        return -(0.104 + 0.034 * math.sqrt(max(0.0, 1.0 - (x / 0.212) ** 2)) + 0.012 * math.exp(-((z - 1.265) / 0.085) ** 2))

    def y_back(x, z):
        return 0.102 + 0.034 * math.sqrt(max(0.0, 1.0 - (x / 0.212) ** 2)) + 0.008 * math.exp(-((z - 1.27) / 0.10) ** 2)

    add(create_curved_panel("VestFront", 0.170, 1.075, 1.385, y_front, 0.034, mat_gear, nx=18, nz=9, trim=0.70), tint=tint_of(0.95))
    add(create_curved_panel("VestBack", 0.170, 1.075, 1.395, y_back, 0.030, mat_gear, nx=18, nz=9, trim=0.45, flip=True), tint=tint_of(0.95))
    for sx in (-1.0, 1.0):
        pts = [(sx * 0.168, y_front(sx * 0.168, 1.085 + k * (1.37 - 1.085) / 6.0) - 0.012, 1.085 + k * (1.37 - 1.085) / 6.0) for k in range(7)]
        add(create_tube("VestEdge_%d" % int(sx), pts, 0.0050, mat_gear, sides=6), tint=tint_of(0.70))
    for r in range(4):
        zz = 1.098 + r * 0.036
        add(create_curved_panel("PALS_F%d" % r, 0.146, zz, zz + 0.018, lambda x, z: y_front(x, z) - 0.0046, 0.0035, mat_gear, nx=14, nz=1), tint=tint_of(0.80))

    cum = [
        (1.072, 0.166, 0.124, -0.002, {"squareness": 0.35}),
        (1.10, 0.176, 0.136, -0.002, {"squareness": 0.40}),
        (1.16, 0.178, 0.137, -0.002, {"squareness": 0.40}),
        (1.222, 0.170, 0.128, -0.002, {"squareness": 0.35}),
    ]
    add(create_loft_mesh("Cummerbund", cum, mat_gear, subdiv=1), tint=tint_of(0.93))
    for side in (-1.0, 1.0):
        add(create_bevel_box("SidePouch_%d" % int(side), (side * 0.190, 0.004, 1.135), (0.040, 0.092, 0.095), mat_gear, 0.016, 2), tint=tint_of(0.88))
        add(create_bevel_box("SidePouchFlap_%d" % int(side), (side * 0.193, 0.004, 1.186), (0.044, 0.096, 0.022), mat_gear, 0.009, 2), tint=tint_of(0.78))
        add(create_tube("SidePouchCord_%d" % int(side), [(side * 0.211, 0.004, 1.180), (side * 0.213, 0.004, 1.130), (side * 0.211, 0.004, 1.105)], 0.0030, mat_gear, sides=5), tint=tint_of(0.55))

    for sx in (-1.0, 1.0):
        strap = [(-0.129, 1.352), (-0.127, 1.386), (-0.114, 1.412), (-0.078, 1.427), (-0.016, 1.435),
                 (0.045, 1.432), (0.090, 1.421), (0.122, 1.400), (0.137, 1.376), (0.141, 1.345)]
        add(create_strap_x("ShoulderStrap_%d" % int(sx), strap, sx * 0.094, 0.058, 0.018, mat_gear), tint=tint_of(0.95))
        add(create_strap_x("ShoulderPad_%d" % int(sx), strap[3:7], sx * 0.094, 0.072, 0.030, mat_gear), tint=tint_of(0.82))
        add(create_bevel_box("StrapBuckle_%d" % int(sx), (sx * 0.094, -0.131, 1.384), (0.064, 0.014, 0.026), mat_gear, 0.004, 1), tint=tint_of(0.62))
        add(create_bevel_box("StrapSlug_%d" % int(sx), (sx * 0.094, 0.145, 1.352), (0.064, 0.014, 0.030), mat_gear, 0.004, 1), tint=tint_of(0.62))

    # triple mag pouches (flaps, bungee retention, pull tabs, magazine tops)
    for i, px in enumerate((-0.087, 0.0, 0.087)):
        zc = 1.118
        y0 = y_front(px, zc)
        add(create_bevel_box("MagPouch_%d" % i, (px, y0 - 0.022, zc), (0.070, 0.042, 0.112), mat_gear, 0.013, 2), tint=tint_of(0.90))
        add(create_bevel_box("MagFlap_%d" % i, (px, y0 - 0.025, zc + 0.049), (0.072, 0.048, 0.028), mat_gear, 0.009, 2), tint=tint_of(0.80))
        add(create_bevel_box("MagTop_%d" % i, (px, y0 - 0.019, zc + 0.064), (0.031, 0.020, 0.020), mat_metal, 0.004, 1))
        yf = y0 - 0.046
        add(create_tube("MagCord_%d" % i, [(px - 0.023, yf, zc + 0.030), (px - 0.021, yf - 0.004, zc - 0.004), (px, yf - 0.006, zc - 0.020), (px + 0.021, yf - 0.004, zc - 0.004), (px + 0.023, yf, zc + 0.030)], 0.0030, mat_gear, sides=6), tint=tint_of(0.50))
        add(create_bevel_box("MagPull_%d" % i, (px, yf - 0.004, zc + 0.045), (0.014, 0.006, 0.026), mat_gear, 0.002, 1), tint=tint_of(0.66))

    ay = y_front(0.0, 1.303)
    add(create_bevel_box("AdminPouch", (0.0, ay - 0.016, 1.302), (0.150, 0.030, 0.070), mat_gear, 0.012, 2), tint=tint_of(0.94))
    add(create_bevel_box("AdminZip", (0.0, ay - 0.032, 1.332), (0.134, 0.006, 0.007), mat_metal, 0.002, 1), tint=tint_of(0.75))
    add(create_bevel_box("AdminPull", (0.058, ay - 0.035, 1.322), (0.008, 0.005, 0.022), mat_gear, 0.002, 1), tint=tint_of(0.60))

    radx, rady = 0.116, y_front(0.116, 1.340) - 0.026
    add(create_bevel_box("Radio", (radx, rady, 1.343), (0.046, 0.032, 0.096), mat_metal, 0.006, 2), tint=tint_of(0.82))
    add(create_ellipsoid("RadioKnob", (radx + 0.008, rady, 1.393), (0.008, 0.010, 0.007), mat_metal, segs=12, rings=6))
    add(create_tube("RadioAntenna", [(radx + 0.004, rady + 0.004, 1.388), (radx + 0.008, rady + 0.022, 1.470), (radx + 0.014, rady + 0.040, 1.560), (radx + 0.018, rady + 0.055, 1.660)], 0.0032, mat_metal, sides=6, end_radius=0.0015), tint=tint_of(0.55))
    add(create_tube("RadioCable", [(radx - 0.008, rady + 0.014, 1.294), (radx - 0.030, rady + 0.020, 1.268), (radx - 0.062, rady + 0.012, 1.252), (radx - 0.080, rady + 0.010, 1.226)], 0.0036, mat_gear, sides=6), tint=tint_of(0.55))

    # assault pack: rounded lofted bag, pockets, compression straps, handle, zipper, hydro tube
    pack_profiles = [
        (1.085, 0.060, 0.030, 0.150, {"squareness": 0.30}),
        (1.12, 0.090, 0.048, 0.162, {"squareness": 0.32}),
        (1.20, 0.105, 0.060, 0.168, {"squareness": 0.34}),
        (1.29, 0.106, 0.060, 0.166, {"squareness": 0.34}),
        (1.35, 0.090, 0.046, 0.160, {"squareness": 0.30}),
        (1.388, 0.050, 0.026, 0.150, {"squareness": 0.20}),
    ]
    add(create_loft_mesh("AssaultPack", pack_profiles, mat_gear, subdiv=1), tint=tint_of(0.92))
    add(create_bevel_box("PackPocket", (0.0, 0.231, 1.175), (0.152, 0.034, 0.112), mat_gear, 0.011, 2), tint=tint_of(0.86))
    add(create_bevel_box("PackPocketFlap", (0.0, 0.236, 1.226), (0.148, 0.026, 0.020), mat_gear, 0.007, 2), tint=tint_of(0.78))
    for sx in (-1.0, 1.0):
        add(create_bevel_box("PackSide_%d" % int(sx), (sx * 0.108, 0.166, 1.165), (0.032, 0.070, 0.105), mat_gear, 0.014, 2), tint=tint_of(0.84))
        add(create_bevel_box("PackStrap_%d" % int(sx), (sx * 0.062, 0.232, 1.292), (0.018, 0.012, 0.145), mat_gear, 0.004, 1, (0.0, 0.0, sx * 8.0)), tint=tint_of(0.64))
    for zz in (1.150, 1.272):
        add(create_bevel_box("PackCompress_%.0f" % (zz * 100.0), (0.0, 0.240, zz), (0.214, 0.010, 0.018), mat_gear, 0.004, 1), tint=tint_of(0.62))
    add(create_tube("PackHandle", [(-0.036, 0.152, 1.376), (-0.020, 0.150, 1.398), (0.020, 0.150, 1.398), (0.036, 0.152, 1.376)], 0.0055, mat_gear, sides=6), tint=tint_of(0.58))
    add(create_tube("PackZip", [(-0.086, 0.208, 1.336), (-0.050, 0.214, 1.346), (0.0, 0.216, 1.349), (0.050, 0.214, 1.346), (0.086, 0.208, 1.336)], 0.0028, mat_gear, sides=5), tint=tint_of(0.42))
    add(create_tube("HydroTube", [(0.070, 0.200, 1.345), (0.092, 0.120, 1.400), (0.090, 0.020, 1.438), (0.078, -0.070, 1.415), (0.064, -0.125, 1.355), (0.055, -0.150, 1.305)], 0.0045, mat_gear, sides=6), tint=tint_of(0.50))

    # battle belt (lofted band, not a slab) + buckle + keepers
    belt_profiles = [
        (0.972, 0.157, 0.111, -0.001, {"squareness": 0.35}),
        (0.992, 0.166, 0.119, -0.001, {"squareness": 0.38}),
        (1.036, 0.165, 0.118, -0.001, {"squareness": 0.38}),
        (1.052, 0.157, 0.111, -0.001, {"squareness": 0.30}),
    ]
    add(create_loft_mesh("BattleBelt", belt_profiles, mat_gear, subdiv=1), rule="pelvis", tint=tint_of(0.93))
    add(create_bevel_box("BeltBuckle", (0.0, -0.122, 1.014), (0.056, 0.020, 0.046), mat_metal, 0.006, 2), rule="pelvis", tint=tint_of(0.86))
    add(create_bevel_box("BeltBuckleBar", (0.0, -0.133, 1.014), (0.022, 0.008, 0.034), mat_metal, 0.002, 1), rule="pelvis", tint=tint_of(0.55))
    for bx in (-0.060, 0.060):
        add(create_bevel_box("BeltKeeper_%d" % int(bx * 100.0), (bx, -0.116, 1.018), (0.016, 0.012, 0.062), mat_gear, 0.004, 1), rule="pelvis", tint=tint_of(0.76))

    add(create_bevel_box("DumpPouch", (0.072, 0.150, 0.978), (0.132, 0.056, 0.122), mat_gear, 0.020, 2), rule="pelvis", tint=tint_of(0.86))
    add(create_bevel_box("DumpPouchFlap", (0.072, 0.155, 1.030), (0.128, 0.050, 0.024), mat_gear, 0.009, 2), rule="pelvis", tint=tint_of(0.76))
    add(create_bevel_box("DumpBuckle", (0.072, 0.182, 1.026), (0.028, 0.010, 0.024), mat_metal, 0.004, 1), rule="pelvis", tint=tint_of(0.62))
    for side in (-1.0, 1.0):
        add(create_bevel_box("HipPouch_%d" % int(side), (side * 0.170, 0.006, 0.995), (0.046, 0.108, 0.102), mat_gear, 0.015, 2), rule="pelvis", tint=tint_of(0.88))
        add(create_bevel_box("HipPouchFlap_%d" % int(side), (side * 0.174, 0.006, 1.040), (0.042, 0.112, 0.022), mat_gear, 0.009, 2), rule="pelvis", tint=tint_of(0.78))

    # right-thigh drop platform + straps
    for zz in (0.800, 0.712):
        band = [(zz - 0.014, 0.083, 0.088, -0.002, {"ox": 0.139, "squareness": 0.05}), (zz, 0.0875, 0.0925, -0.002, {"ox": 0.139, "squareness": 0.05}), (zz + 0.014, 0.083, 0.088, -0.002, {"ox": 0.139, "squareness": 0.05})]
        add(create_loft_mesh("ThighStrap_%.0f" % (zz * 100.0), band, mat_gear, subdiv=0), rule="leg_r", tint=tint_of(0.78))
    add(create_bevel_box("ThighPlatform", (0.226, -0.012, 0.752), (0.024, 0.090, 0.130), mat_gear, 0.010, 2), rule="leg_r", tint=tint_of(0.86))
    add(create_bevel_box("ThighPouch", (0.240, -0.012, 0.750), (0.022, 0.074, 0.100), mat_gear, 0.009, 2), rule="leg_r", tint=tint_of(0.82))

    # thigh cargo pockets + flaps + buttons
    for side in (-1.0, 1.0):
        lr = "leg_r" if side > 0 else "leg_l"
        add(create_bevel_box("CargoPocket_%d" % int(side), (side * 0.204, 0.006, 0.752), (0.022, 0.096, 0.132), mat_uniform, 0.008, 2, (0.0, side * 4.0, 0.0)), rule=lr, tint=tint_of(0.95))
        add(create_bevel_box("CargoFlap_%d" % int(side), (side * 0.208, 0.006, 0.812), (0.026, 0.100, 0.028), mat_uniform, 0.007, 2, (0.0, side * 4.0, 0.0)), rule=lr, tint=tint_of(0.84))
        add(create_ellipsoid("CargoSnap_%d" % int(side), (side * 0.221, 0.006, 0.804), (0.006, 0.010, 0.010), mat_metal, segs=10, rings=6), rule=lr, tint=tint_of(0.70))

    # knee pads: rounded pads, caps and bands instead of boxes
    for side in (-1.0, 1.0):
        cx = side * 0.135
        lr = "leg_r" if side > 0 else "leg_l"
        add(create_ellipsoid("KneePad_%d" % int(side), (cx, -0.064, 0.490), (0.050, 0.030, 0.070), mat_gear, segs=20, rings=12), rule=lr, tint=tint_of(0.86))
        add(create_ellipsoid("KneeCap_%d" % int(side), (cx, -0.086, 0.490), (0.032, 0.016, 0.046), mat_gear, segs=18, rings=10), rule=lr, tint=tint_of(0.68))
        for zz in (0.523, 0.457):
            band = [(zz - 0.010, 0.066, 0.071, 0.0, {"ox": cx}), (zz, 0.0695, 0.0745, 0.0, {"ox": cx}), (zz + 0.010, 0.066, 0.071, 0.0, {"ox": cx})]
            add(create_loft_mesh("KneeStrap_%d_%.0f" % (int(side), zz * 100.0), band, mat_gear, subdiv=0), rule=lr, tint=tint_of(0.72))

    # uniform structure: outer leg seams, stand collar, neck gaiter, front zip
    for side in (-1.0, 1.0):
        lr = "leg_r" if side > 0 else "leg_l"
        pts = [(side * 0.222, 0.006, 0.885), (side * 0.219, 0.006, 0.800), (side * 0.216, 0.006, 0.700), (side * 0.207, 0.006, 0.600),
               (side * 0.199, 0.006, 0.520), (side * 0.201, 0.008, 0.420), (side * 0.197, 0.008, 0.320), (side * 0.187, 0.006, 0.200), (side * 0.183, 0.004, 0.135)]
        add(create_tube("LegSeam_%d" % int(side), pts, 0.0026, mat_uniform, sides=5), rule=lr, tint=tint_of(0.76))
    gaiter = [(1.394, 0.070, 0.066, 0.004, {"fold_amp": 0.035, "fold_freq": 7}), (1.425, 0.079, 0.075, 0.003, {"fold_amp": 0.02}), (1.462, 0.077, 0.072, 0.004, {}), (1.490, 0.066, 0.064, 0.006, {})]
    add(create_loft_mesh("NeckGaiter", gaiter, mat_gear, subdiv=1), rule="neck", tint=tint_of(0.82))
    collar = [(1.470, 0.064, 0.060, 0.006, {}), (1.495, 0.062, 0.058, 0.006, {}), (1.514, 0.060, 0.056, 0.007, {})]
    add(create_loft_mesh("StandCollar", collar, mat_uniform, subdiv=1), rule="neck", tint=tint_of(0.92))
    zip_pts = [(0.0, -0.059, 1.512), (0.0, -0.062, 1.478), (0.0, -0.074, 1.440), (0.0, -0.096, 1.405), (0.0, -0.108, 1.386)]
    add(create_tube("FrontZip", zip_pts, 0.0030, mat_metal, sides=5), rule="neck", tint=tint_of(0.45))

    return parts


def create_armature(with_arms=False):
    arm_data = bpy.data.armatures.new("Rig")
    arm_obj = bpy.data.objects.new("Rig", arm_data)
    bpy.context.collection.objects.link(arm_obj)
    bpy.context.view_layer.objects.active = arm_obj
    bpy.ops.object.mode_set(mode="EDIT")

    eb = arm_data.edit_bones

    def add_bone(name, head_pt, tail_pt, parent_bone=None):
        b = eb.new(name)
        b.head = Vector(head_pt)
        b.tail = Vector(tail_pt)
        b.roll = 0.0
        if parent_bone:
            b.parent = parent_bone
        return b

    # Match HumanoidRig.BONES rest positions & IDENTITY orientation exactly.
    # Every bone points +Z (tail = head + (0, 0, 0.20)) so glTF export gives Basis.IDENTITY.
    pelvis = add_bone("pelvis", (0.0, 0.0, 0.95), (0.0, 0.0, 1.15))
    spine = add_bone("spine", (0.0, 0.0, 1.15), (0.0, 0.0, 1.35), pelvis)
    add_bone("head", (0.0, 0.0, 1.56), (0.0, 0.0, 1.76), spine)

    thigh_l = add_bone("thigh_l", (-0.135, 0.0, 0.95), (-0.135, 0.0, 1.15), pelvis)
    thigh_r = add_bone("thigh_r", (0.135, 0.0, 0.95), (0.135, 0.0, 1.15), pelvis)
    add_bone("shin_l", (-0.135, 0.0, 0.50), (-0.135, 0.0, 0.70), thigh_l)
    add_bone("shin_r", (0.135, 0.0, 0.50), (0.135, 0.0, 0.70), thigh_r)

    if with_arms:
        # Skinned A-pose arm chain: rest basis stays IDENTITY (tail = head + (0,0,0.20), roll 0).
        # Blender Y = -Godot Z, Blender Z = Godot Y.
        spine_b = arm_data.edit_bones.get("spine")
        for side, sgn in (("l", -1.0), ("r", 1.0)):
            sh = (sgn * 0.168, 0.020, 1.425)
            el = (sgn * 0.190, 0.030, 1.111)
            wr = (sgn * 0.202, 0.048, 0.792)
            b_ua = add_bone("upper_arm_" + side, sh, (sh[0], sh[1], sh[2] + 0.20), spine_b)
            b_fa = add_bone("forearm_" + side, el, (el[0], el[1], el[2] + 0.20), b_ua)
            add_bone("hand_" + side, wr, (wr[0], wr[1], wr[2] + 0.20), b_fa)

    bpy.ops.object.mode_set(mode="OBJECT")
    return arm_obj


def join_and_skin(objs, arm_obj, tagged=False):
    # Mirror each closed part individually across Y so Blender -Y front becomes Godot -Z.
    for o in objs:
        bm = bmesh.new()
        bm.from_mesh(o.data)
        mat_world = o.matrix_world
        bmesh.ops.transform(bm, matrix=mat_world, verts=bm.verts)
        o.matrix_world = Matrix.Identity(4)
        for v in bm.verts:
            v.co.y = -v.co.y
        bmesh.ops.reverse_faces(bm, faces=bm.faces)
        bm.to_mesh(o.data)
        bm.free()

    bpy.ops.object.select_all(action="DESELECT")
    for o in objs:
        o.select_set(True)
    bpy.context.view_layer.objects.active = objs[0]
    bpy.ops.object.join()
    body_obj = bpy.context.view_layer.objects.active
    body_obj.name = "SoldierMesh"

    bone_names = ["pelvis", "spine", "head", "thigh_l", "thigh_r", "shin_l", "shin_r"]

    if not tagged:
        # Legacy path (boss etc.): smooth anatomical blending purely by z/x.
        vgroups = {name: body_obj.vertex_groups.new(name=name) for name in bone_names}

        def smoothstep(edge0, edge1, x):
            t = max(0.0, min(1.0, (x - edge0) / (edge1 - edge0)))
            return t * t * (3.0 - 2.0 * t)

        for v in body_obj.data.vertices:
            x, y, z = v.co.x, v.co.y, v.co.z
            w = {name: 0.0 for name in bone_names}
            if z >= 1.48:
                t_head = smoothstep(1.48, 1.55, z)
                w["head"] = t_head
                w["spine"] = 1.0 - t_head
            elif z >= 1.02:
                t_spine = smoothstep(1.02, 1.12, z)
                w["spine"] = t_spine
                w["pelvis"] = 1.0 - t_spine
            elif z >= 0.88:
                t_hip = smoothstep(0.88, 0.96, z)
                w["pelvis"] = t_hip
                w["thigh_l" if x < 0 else "thigh_r"] = 1.0 - t_hip
            elif z >= 0.45:
                t_knee = smoothstep(0.45, 0.53, z)
                if x < 0:
                    w["thigh_l"] = t_knee
                    w["shin_l"] = 1.0 - t_knee
                else:
                    w["thigh_r"] = t_knee
                    w["shin_r"] = 1.0 - t_knee
            else:
                w["shin_l" if x < 0 else "shin_r"] = 1.0
            for name, weight in w.items():
                if weight > 0.001:
                    vgroups[name].add([v.index], weight, "REPLACE")
    else:
        # Tagged path: per-part vertex groups were already written by assign_part_weights().
        # Make sure all 7 groups exist even if a rule never touched one of them.
        for name in (BODY_BONE_NAMES if tagged else bone_names):
            if body_obj.vertex_groups.get(name) is None:
                body_obj.vertex_groups.new(name=name)

    body_obj.parent = arm_obj
    mod = body_obj.modifiers.new("Armature", "ARMATURE")
    mod.object = arm_obj
    return body_obj


def _join_named(parts, name):
    bpy.ops.object.select_all(action="DESELECT")
    for p in parts:
        p.select_set(True)
    bpy.context.view_layer.objects.active = parts[0]
    bpy.ops.object.join()
    obj = bpy.context.view_layer.objects.active
    obj.name = name
    return obj


def build_arm_parts(mat_uniform, mat_glove):
    """Unit-length arm segments (-0.5..0.5 along Z) + gloves. Extra sleeve details are
    joined back into UpperArm/ForeArm so the 4-node contract (UpperArm, ForeArm,
    GloveR, GloveL) and scaled-by-elbow-length convention stay intact."""
    arm_objs = []

    ua_profiles = [
        (-0.50, 0.046, 0.046, 0.0, {}),
        (-0.34, 0.050, 0.050, 0.0, {"fold_amp": 0.055}),
        (-0.16, 0.055, 0.056, 0.0, {"fold_amp": 0.045}),
        (0.06, 0.058, 0.059, 0.0, {"fold_amp": 0.032}),
        (0.32, 0.060, 0.060, 0.0, {"fold_amp": 0.036}),
        (0.50, 0.050, 0.050, 0.0, {}),
    ]
    upper = create_loft_mesh("UpperArm", ua_profiles, mat_uniform, subdiv=1)
    elbow_pad = create_ellipsoid("ElbowPadTmp", (0.0, 0.040, -0.46), (0.036, 0.022, 0.050), mat_glove, segs=16, rings=10)
    arm_objs.append(_join_named([upper, elbow_pad], "UpperArm"))

    fa_profiles = [
        (-0.50, 0.036, 0.036, 0.0, {}),
        (-0.30, 0.042, 0.042, 0.0, {"fold_amp": 0.050}),
        (-0.12, 0.046, 0.045, 0.0, {"fold_amp": 0.036}),
        (0.15, 0.050, 0.049, 0.0, {"fold_amp": 0.030}),
        (0.50, 0.045, 0.045, 0.0, {"fold_amp": 0.020}),
    ]
    fore = create_loft_mesh("ForeArm", fa_profiles, mat_uniform, subdiv=1)
    cuff = create_loft_mesh("CuffTmp", [(-0.52, 0.039, 0.039, 0.0, {}), (-0.48, 0.040, 0.040, 0.0, {}), (-0.44, 0.039, 0.039, 0.0, {})], mat_glove, subdiv=0, n_verts=20)
    pouch = create_bevel_box("SleevePocketTmp", (0.0, -0.047, 0.18), (0.050, 0.018, 0.085), mat_uniform, 0.005, 2)
    arm_objs.append(_join_named([fore, cuff, pouch], "ForeArm"))

    for side_name, sx in [("GloveR", -1.0), ("GloveL", 1.0)]:
        palm = create_bevel_box(side_name + "_Palm", (0.0, 0.0, 0.0), (0.062, 0.084, 0.072), mat_glove, 0.016, 3)
        fingers = create_bevel_box(side_name + "_Fingers", (sx * 0.008, -0.026, 0.024), (0.054, 0.052, 0.028), mat_glove, 0.010, 2, (20, 0, 0))
        thumb = create_bevel_box(side_name + "_Thumb", (sx * 0.030, 0.008, 0.036), (0.024, 0.048, 0.024), mat_glove, 0.008, 2, (0, sx * -20, 0))
        knuckle = create_bevel_box(side_name + "_KnuckleTmp", (0.0, -0.048, 0.044), (0.048, 0.014, 0.026), mat_glove, 0.006, 2)
        arm_objs.append(_join_named([palm, fingers, thumb, knuckle], side_name))

    return arm_objs


ARM_JOINTS_AUTHOR = {
    # authoring Blender coords (front = -Y, mirrored by join_and_skin -> Godot z)
    "l": ((-0.168, -0.020, 1.425), (-0.190, -0.030, 1.111), (-0.202, -0.048, 0.792)),
    "r": ((0.168, -0.020, 1.425), (0.190, -0.030, 1.111), (0.202, -0.048, 0.792)),
}


def _arm_blend(z, kind, side):
    """Unit segment local z: -0.5 = distal end (elbow for UpperArm / wrist for ForeArm)."""
    def ss(x):
        t = max(0.0, min(1.0, x))
        return t * t * (3.0 - 2.0 * t)
    if kind == "upper":
        wf = 0.55 * ss((-0.28 - z) / 0.22)
        return {"upper_arm_" + side: 1.0 - wf, "forearm_" + side: wf}
    if kind == "fore":
        wu = 0.50 * ss((z - 0.30) / 0.20)
        wh = 0.60 * ss((-z - 0.30) / 0.20)
        return {"upper_arm_" + side: wu, "forearm_" + side: 1.0 - wu - wh, "hand_" + side: wh}
    return {"hand_" + side: 1.0}


def _skin_arm_part(obj, kind, side, start, end):
    """Per-vertex weights are computed in unit local space BEFORE moving the mesh into
    the A-pose rest location. Returns nothing; sets ts_rule='' so assign_part_weights
    (which only understands the torso/legs) is skipped in main."""
    obj.vertex_groups.clear()
    groups = {}
    for v in obj.data.vertices:
        w = _arm_blend(v.co.z, kind, side)
        for name, wt in w.items():
            if wt > 0.0005:
                grp = groups.get(name)
                if grp is None:
                    grp = obj.vertex_groups.new(name=name)
                    groups[name] = grp
                grp.add([v.index], wt, "REPLACE")
    s = Vector(start)
    e = Vector(end)
    v = e - s
    L = v.length
    if kind == "glove":
        # glove mesh has fingers toward local +Z: +Z -> distal (wrist -> fingers)
        rot = v.to_track_quat("Z", "Y")
        M = (Matrix.Translation(e) @ rot.to_matrix().to_4x4()
             @ Matrix.Translation((0.0, 0.0, 0.022)))
    else:
        # sleeve segments have the elbow/wrist end at local -Z (same as runtime IK units)
        rot = (-v).to_track_quat("Z", "Y")
        M = (Matrix.Translation((s + e) * 0.5) @ rot.to_matrix().to_4x4()
             @ Matrix.Diagonal((1.0, 1.0, L, 1.0)))
    obj.data.transform(M)
    obj.matrix_world = Matrix.Identity(4)
    obj["ts_rule"] = ""


def build_body_arms(mat_uniform, mat_glove):
    """Skin the existing 4 runtime arm parts (UpperArm/ForeArm/GloveR/GloveL) onto the
    new 6 arm bones and put them in the A-pose, so SoldierMesh carries real sleeves,
    elbow pads, cuffs and gloves in one skin. soldier_arms.glb stays untouched."""
    src = build_arm_parts(mat_uniform, mat_glove)
    by_name = {o.name: o for o in src}
    parts = []
    for side in ("l", "r"):
        sh, el, wr = ARM_JOINTS_AUTHOR[side]
        for base, kind, end in (("UpperArm", "upper", el), ("ForeArm", "fore", wr)):
            o = by_name[base].copy()
            o.data = by_name[base].data.copy()
            bpy.context.collection.objects.link(o)
            o.name = "SkinArm_" + base + "_" + side
            _skin_arm_part(o, kind, side, sh if kind == "upper" else el, end)
            parts.append(o)
        gname = "GloveR" if side == "r" else "GloveL"
        go = by_name[gname].copy()
        go.data = by_name[gname].data.copy()
        bpy.context.collection.objects.link(go)
        go.name = "SkinGlove_" + side
        _skin_arm_part(go, "glove", side, el, wr)
        parts.append(go)
    for o in src:
        bpy.data.objects.remove(o, do_unlink=True)
    return parts


def main():
    clear_scene()
    mat_uniform = make_material("MatUniform", (0.28, 0.33, 0.27), metallic=0.0, roughness=0.85)
    mat_gear = make_material("MatGear", (0.18, 0.20, 0.17), metallic=0.05, roughness=0.72)
    mat_boot = make_material("MatBoot", (0.075, 0.070, 0.065), metallic=0.05, roughness=0.85)
    mat_goggle = make_material("MatGoggle", (0.03, 0.035, 0.04), metallic=0.65, roughness=0.14)
    mat_metal = make_material("MatMetal", (0.12, 0.12, 0.13), metallic=0.55, roughness=0.45)

    objs = []
    torso = build_torso_and_pelvis(mat_uniform)
    torso["ts_rule"] = "torso"
    objs.append(torso)
    for sgn in (-1.0, 1.0):
        leg = build_leg(sgn, mat_uniform)
        leg["ts_rule"] = "leg_r" if sgn > 0 else "leg_l"
        objs.append(leg)
        for p in build_boot(sgn, mat_boot):
            p["ts_rule"] = "boot_r" if sgn > 0 else "boot_l"
            objs.append(p)
        for p in build_boot_details(sgn, mat_boot, mat_gear):
            p["ts_rule"] = "boot_r" if sgn > 0 else "boot_l"
            objs.append(p)
    objs.extend(build_head_and_helmet(mat_gear, mat_goggle, mat_metal, mat_uniform))
    objs.extend(build_tactical_gear(mat_gear, mat_metal, mat_uniform))
    # Skinned arms reuse the MatBoot / MatUniform materials so the runtime whitelist
    # (5 prefixes) covers every surface; no extra MatGlove/MatSkin surface in the body.
    objs.extend(build_body_arms(mat_uniform, mat_boot))

    for o in objs:
        _ensure_tint_layer(o)
        if o.get("ts_rule"):
            assign_part_weights(o, o["ts_rule"])

    arm_obj = create_armature(with_arms=True)
    # join_and_skin(objs, arm_obj, tagged=True): weights already on each part pre-join.
    body_obj = join_and_skin(objs, arm_obj, True)
    add_vertex_colors(body_obj)
    bake_ao(body_obj, rays=16, max_dist=0.30, strength=0.62)
    # Tint 层已乘进 Col，删除它避免导出第二层顶点色。
    tt = body_obj.data.color_attributes.get("Tint")
    if tt is not None:
        body_obj.data.color_attributes.remove(tt)

    # skin weight audit (printed so the reviewer can grep it)
    bad = 0
    max_inf = 0
    for v in body_obj.data.vertices:
        ws = [g.weight for g in v.groups if g.weight > 0.0001]
        if not ws or abs(sum(ws) - 1.0) > 0.01:
            bad += 1
        max_inf = max(max_inf, len(ws))
    print("CHAR_METRICS verts=%d weights_bad=%d max_influences=%d" % (len(body_obj.data.vertices), bad, max_inf))

    body_path = os.path.join(OUT_DIR, "soldier_body.glb")
    bpy.ops.export_scene.gltf(
        filepath=body_path,
        export_format="GLB",
        export_yup=True,
        export_apply=True,
        export_materials="EXPORT",
        export_vertex_color="ACTIVE",
        export_all_vertex_colors=False,
    )
    print("Exported:", body_path)

    clear_scene()
    mat_uniform = make_material("MatUniform", (0.28, 0.33, 0.27), metallic=0.0, roughness=0.85)
    mat_glove = make_material("MatGlove", (0.085, 0.080, 0.075), metallic=0.0, roughness=0.80)
    arm_objs = build_arm_parts(mat_uniform, mat_glove)
    for obj in arm_objs:
        add_vertex_colors(obj)
    arms_path = os.path.join(OUT_DIR, "soldier_arms.glb")
    bpy.ops.export_scene.gltf(
        filepath=arms_path,
        export_format="GLB",
        export_yup=True,
        export_apply=True,
        export_materials="EXPORT",
        export_vertex_color="ACTIVE",
        export_all_vertex_colors=False,
    )
    print("Exported:", arms_path)


if __name__ == "__main__":
    main()
