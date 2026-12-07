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

    for loop in mesh.loops:
        val = max(0.0, min(1.0, values[loop.vertex_index]))
        attr.data[loop.index].color = (val, val, val, 1.0)
    return values


def create_loft_mesh(name, profiles, mat, cap_bottom=True, cap_top=True, subdiv=1):
    """
    Create an organic sculpted mesh by lofting a list of cross-section rings.
    Each profile is a tuple: (z, rx, ry, offset_y, sharpness_list_or_None)
    where rx = half-width (X), ry = half-depth (Y), offset_y = Y center shift.
    Optional 5th element: dict with 'front_flat', 'back_curve', 'pinch_x', 'n_verts', 'tilt_x'.
    """
    n_verts = 24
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
        (1.03, 0.146, 0.102, 0.000, {"squareness": 0.35, "fold_amp": 0.018}),  # belt/waist
        (1.10, 0.148, 0.105, -0.004, {"squareness": 0.35, "fold_amp": 0.015}), # lower ribs
        (1.20, 0.165, 0.116, -0.006, {"squareness": 0.4, "chest_sculpt": 0.012}),  # mid chest
        (1.30, 0.180, 0.118, -0.008, {"squareness": 0.45, "chest_sculpt": 0.016}), # upper chest/lats
        (1.38, 0.168, 0.104, -0.004, {"squareness": 0.35}), # shoulder/clavicle line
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
        (0.88, 0.090, 0.092, -0.003, {"ox": ox * 0.97, "fold_amp": 0.014}), # upper thigh
        (0.76, 0.083, 0.086, -0.006, {"ox": ox, "fold_amp": 0.012}),        # mid thigh (quads)
        (0.62, 0.072, 0.075, -0.004, {"ox": ox, "fold_amp": 0.015}),        # lower thigh
        (0.52, 0.064, 0.068, 0.000, {"ox": ox}),                            # above knee
        (0.49, 0.062, 0.066, 0.002, {"ox": ox}),                            # knee joint
        (0.42, 0.066, 0.072, 0.010, {"ox": ox}),                            # upper calf (gastrocnemius)
        (0.32, 0.062, 0.068, 0.012, {"ox": ox, "fold_amp": 0.012}),         # mid calf
        (0.20, 0.052, 0.056, 0.006, {"ox": ox, "fold_amp": 0.015}),         # lower shin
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


def build_head_and_helmet(mat_skin, mat_gear, mat_goggle, mat_metal):
    parts = []
    # Neck & Head (from Z=1.41 to Z=1.72)
    neck_head_profiles = [
        (1.415, 0.058, 0.056, 0.004, {}),                     # base of neck
        (1.475, 0.050, 0.050, 0.004, {}),                     # mid neck
        (1.515, 0.054, 0.060, -0.004, {}),                    # under chin
        (1.545, 0.072, 0.082, -0.008, {"squareness": 0.2}),   # jawline
        (1.585, 0.080, 0.090, -0.006, {"squareness": 0.15}),  # cheekbones
        (1.625, 0.084, 0.094, -0.002, {"squareness": 0.1}),   # brow / temples
        (1.675, 0.082, 0.090, 0.002, {}),                     # upper cranium
        (1.715, 0.058, 0.065, 0.004, {}),                     # crown
        (1.730, 0.022, 0.025, 0.004, {}),                     # top
    ]
    parts.append(create_loft_mesh("HeadNeck", neck_head_profiles, mat_skin, subdiv=1))

    # Balaclava / lower face mask hugging jaw & chin cleanly without clipping
    mask_profiles = [
        (1.500, 0.060, 0.066, -0.004, {}),
        (1.540, 0.079, 0.090, -0.009, {"squareness": 0.2}),
        (1.578, 0.086, 0.096, -0.007, {"squareness": 0.15}),
        (1.592, 0.085, 0.092, -0.004, {}),
    ]
    parts.append(create_loft_mesh("FaceMask", mask_profiles, mat_gear, subdiv=1))

    # FAST High-cut Helmet shell (Z=1.58 to Z=1.76, full wrap around back & sides)
    helmet_profiles = [
        (1.568, 0.096, 0.104, 0.012, {"squareness": 0.15}),   # rear nape & ear rim
        (1.615, 0.106, 0.114, 0.002, {"squareness": 0.15}),   # brow/temple rim
        (1.655, 0.112, 0.120, 0.000, {"squareness": 0.1}),    # mid dome
        (1.700, 0.104, 0.112, 0.002, {}),                     # upper dome
        (1.740, 0.076, 0.084, 0.003, {}),                     # crown
        (1.762, 0.034, 0.038, 0.004, {}),                     # apex
    ]
    parts.append(create_loft_mesh("HelmetShell", helmet_profiles, mat_gear, subdiv=2))

    # Helmet details: NVG shroud on forehead + ARC side rails + rear counterweight pouch
    parts.append(create_bevel_box("HelmetNVGShroud", (0.0, -0.115, 1.652), (0.040, 0.020, 0.046), mat_metal, 0.004, 2, (-12, 0, 0)))
    for side in (-1.0, 1.0):
        parts.append(create_bevel_box(f"HelmetRail_{side}", (side * 0.106, -0.015, 1.628), (0.014, 0.115, 0.020), mat_gear, 0.004, 2))
    parts.append(create_bevel_box("HelmetCounterweight", (0.0, 0.112, 1.615), (0.092, 0.032, 0.052), mat_gear, 0.010, 2, (10, 0, 0)))

    # Tactical Goggles (cleanly seated over eyes without slicing face)
    parts.append(create_bevel_box("GoggleFrame", (0.0, -0.098, 1.608), (0.144, 0.026, 0.038), mat_gear, 0.008, 2))
    parts.append(create_bevel_box("GoggleLens", (0.0, -0.106, 1.608), (0.126, 0.014, 0.026), mat_goggle, 0.004, 2))
    return parts


def build_tactical_gear(mat_gear, mat_metal, mat_uniform):
    parts = []
    # Plate Carrier Front & Back (shooter's cut contours)
    parts.append(create_bevel_box("VestFront", (0.0, -0.118, 1.225), (0.275, 0.048, 0.295), mat_gear, 0.018, 3))
    parts.append(create_bevel_box("VestBack", (0.0, 0.115, 1.235), (0.275, 0.048, 0.315), mat_gear, 0.018, 3))

    # Shoulder pads & cummerbund
    for side in (-1.0, 1.0):
        parts.append(create_bevel_box(f"ShoulderStrap_{side}", (side * 0.102, 0.0, 1.392), (0.058, 0.225, 0.034), mat_gear, 0.012, 2))
        parts.append(create_bevel_box(f"Cummerbund_{side}", (side * 0.156, 0.0, 1.130), (0.028, 0.205, 0.095), mat_gear, 0.008, 2))

    # Triple Mag Pouches on front
    for i in range(3):
        px = (i - 1) * 0.084
        parts.append(create_bevel_box(f"MagPouch_{i}", (px, -0.152, 1.115), (0.072, 0.042, 0.128), mat_gear, 0.010, 2))
        parts.append(create_bevel_box(f"MagCap_{i}", (px, -0.155, 1.178), (0.064, 0.036, 0.022), mat_metal, 0.005, 2))

    # Upper Chest Admin Pouch
    parts.append(create_bevel_box("AdminPouch", (0.0, -0.145, 1.275), (0.145, 0.028, 0.085), mat_gear, 0.008, 2))

    # Contoured Assault Pack on back
    parts.append(create_bevel_box("AssaultPack", (0.0, 0.165, 1.230), (0.225, 0.072, 0.255), mat_gear, 0.024, 3))
    parts.append(create_bevel_box("PackPocket", (0.0, 0.202, 1.175), (0.175, 0.030, 0.125), mat_gear, 0.012, 2))

    # PRC-152 Radio + Whip Antenna
    parts.append(create_bevel_box("Radio", (0.112, -0.148, 1.315), (0.048, 0.034, 0.098), mat_metal, 0.006, 2))
    parts.append(create_bevel_box("RadioAntenna", (0.124, -0.148, 1.430), (0.008, 0.008, 0.145), mat_metal, 0.002, 1))

    # Battle Belt + Buckle + Rear Dump Pouch + Side Pouches
    parts.append(create_bevel_box("BattleBelt", (0.0, 0.0, 1.015), (0.318, 0.228, 0.056), mat_gear, 0.016, 2))
    parts.append(create_bevel_box("BeltBuckle", (0.0, -0.118, 1.015), (0.058, 0.018, 0.044), mat_metal, 0.004, 2))
    parts.append(create_bevel_box("DumpPouch", (0.0, 0.138, 0.965), (0.175, 0.062, 0.115), mat_gear, 0.018, 2))
    for side in (-1.0, 1.0):
        parts.append(create_bevel_box(f"HipPouch_{side}", (side * 0.168, 0.0, 0.985), (0.042, 0.115, 0.105), mat_gear, 0.012, 2))

    # Cargo Pockets on thighs (uniform fabric, flush against thigh)
    for side in (-1.0, 1.0):
        parts.append(create_bevel_box(f"CargoPocket_{side}", (side * 0.204, 0.004, 0.745), (0.022, 0.095, 0.135), mat_uniform, 0.007, 2, (0, side * 4, 0)))

    # Tactical Knee Pads
    for side in (-1.0, 1.0):
        parts.append(create_bevel_box(f"KneePad_{side}", (side * 0.135, -0.068, 0.490), (0.088, 0.036, 0.105), mat_gear, 0.014, 3))
        parts.append(create_bevel_box(f"KneeCap_{side}", (side * 0.135, -0.082, 0.490), (0.070, 0.022, 0.075), mat_metal, 0.008, 2))

    # 肩甲：战术背心自带的软肩垫，压住三角肌，轮廓不再是光溜溜的圆肩。
    for side in (-1.0, 1.0):
        parts.append(create_bevel_box(f"ShoulderPad_{side}", (side * 0.150, 0.005, 1.360),
                                      (0.090, 0.150, 0.090), mat_gear, 0.030, 3,
                                      (0.0, 0.0, side * -12.0)))
        parts.append(create_bevel_box(f"ShoulderStrapTop_{side}", (side * 0.112, 0.010, 1.392),
                                      (0.050, 0.190, 0.026), mat_gear, 0.008, 2))

    # 斜挎带：从左肩到右腰，战术兵身上最有识别度的一条线。
    # 绕 Y 轴转才是「斜跨在胸前」（XZ 平面内），绕 Z 转会变成一根竖着的柱子。
    parts.append(create_bevel_box("Sling", (0.030, -0.112, 1.235), (0.052, 0.030, 0.540),
                                  mat_gear, 0.010, 2, (0.0, 24.0, 0.0)))

    # 头盔下巴带（横在下颌前方的一条窄带）+ 护目镜固定带
    parts.append(create_bevel_box("HelmetChinStrap", (0.0, -0.046, 1.512),
                                  (0.132, 0.062, 0.016), mat_gear, 0.006, 2))
    # 战术领子：盖住脖子，脖子不会光溜溜地杵在头盔下面
    parts.append(create_bevel_box("NeckCollar", (0.0, 0.004, 1.452),
                                  (0.172, 0.158, 0.092), mat_gear, 0.012, 2))
    parts.append(create_bevel_box("GoggleStrap", (0.0, 0.060, 1.616),
                                  (0.236, 0.020, 0.030), mat_gear, 0.008, 2))

    # 电台手咪与线：胸前那根带线的小方块，比光秃秃的背包真实。
    parts.append(create_bevel_box("RadioMic", (0.052, -0.160, 1.232),
                                  (0.030, 0.030, 0.052), mat_metal, 0.006, 2))
    parts.append(create_bevel_box("RadioCable", (0.070, -0.150, 1.190),
                                  (0.012, 0.012, 0.090), mat_gear, 0.004, 1,
                                  (10.0, 0.0, 0.0)))

    return parts


def create_armature():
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

    bpy.ops.object.mode_set(mode="OBJECT")
    return arm_obj


def join_and_skin(objs, arm_obj):
    # Mirror each closed part individually across Y so Blender +Y becomes forward -> Godot -Z,
    # and reverse face winding (a reflection always inverts normals) before joining.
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

    # Assign bone vertex groups with smooth anatomical blending
    bone_names = ["pelvis", "spine", "head", "thigh_l", "thigh_r", "shin_l", "shin_r"]
    vgroups = {name: body_obj.vertex_groups.new(name=name) for name in bone_names}

    def smoothstep(edge0, edge1, x):
        t = max(0.0, min(1.0, (x - edge0) / (edge1 - edge0)))
        return t * t * (3.0 - 2.0 * t)

    for v in body_obj.data.vertices:
        x, y, z = v.co.x, v.co.y, v.co.z
        w = {name: 0.0 for name in bone_names}

        if z >= 1.48:
            # Neck -> Head transition (1.48 to 1.55)
            t_head = smoothstep(1.48, 1.55, z)
            w["head"] = t_head
            w["spine"] = 1.0 - t_head
        elif z >= 1.02:
            # Pelvis -> Spine transition (1.02 to 1.12)
            t_spine = smoothstep(1.02, 1.12, z)
            w["spine"] = t_spine
            w["pelvis"] = 1.0 - t_spine
        elif z >= 0.88:
            # Hip -> Thighs transition (0.88 to 0.96)
            t_hip = smoothstep(0.88, 0.96, z)
            w["pelvis"] = t_hip
            if x < 0:
                w["thigh_l"] = 1.0 - t_hip
            else:
                w["thigh_r"] = 1.0 - t_hip
        elif z >= 0.45:
            # Thigh -> Shin transition around knee (0.45 to 0.53)
            t_knee = smoothstep(0.45, 0.53, z)
            if x < 0:
                w["thigh_l"] = t_knee
                w["shin_l"] = 1.0 - t_knee
            else:
                w["thigh_r"] = t_knee
                w["shin_r"] = 1.0 - t_knee
        else:
            if x < 0:
                w["shin_l"] = 1.0
            else:
                w["shin_r"] = 1.0

        for name, weight in w.items():
            if weight > 0.001:
                vgroups[name].add([v.index], weight, "REPLACE")

    body_obj.parent = arm_obj
    mod = body_obj.modifiers.new("Armature", "ARMATURE")
    mod.object = arm_obj
    return body_obj


def build_arm_parts(mat_uniform, mat_glove):
    # Export sculpted arm segments in soldier_arms.glb:
    # Each segment is centered at origin or extends from origin along -Y (in Blender: -Z? No, in Godot Y-up, Blender +Z is Godot +Y, so -Z in Blender = -Y in Godot!)
    # Wait: in Godot _limb_taper builds along Y from -L/2 to +L/2.
    # So in Blender, building each arm segment along Z from -L/2 to +L/2 means in Godot it is aligned along Y from -L/2 to +L/2!
    arm_objs = []

    # UpperArm (length = 1.0 normalized, or 0.30m? Let's normalize length=1.0 so we can scale Y to any seg_len!)
    # Wait: normalizing to height=1.0 (Z from -0.5 to +0.5) lets Godot scale_y = seg_len for any arm length!
    ua_profiles = [
        (-0.50, 0.046, 0.046, 0.0, {}),                 # elbow end
        (-0.28, 0.051, 0.051, 0.0, {}),                 # lower bicep
        (0.00, 0.056, 0.058, 0.0, {}),                  # mid bicep/tricep
        (0.32, 0.060, 0.060, 0.0, {}),                  # deltoid lower
        (0.50, 0.050, 0.050, 0.0, {}),                  # shoulder socket
    ]
    arm_objs.append(create_loft_mesh("UpperArm", ua_profiles, mat_uniform, subdiv=1))

    fa_profiles = [
        (-0.50, 0.036, 0.036, 0.0, {}),                 # wrist cuff
        (-0.22, 0.043, 0.042, 0.0, {}),                 # lower forearm
        (0.15, 0.050, 0.049, 0.0, {}),                  # brachioradialis bulge
        (0.50, 0.045, 0.045, 0.0, {}),                  # elbow end
    ]
    arm_objs.append(create_loft_mesh("ForeArm", fa_profiles, mat_uniform, subdiv=1))

    # Sculpted tactical glove (palm + knuckles + curled fingers + thumb)
    for side_name, sx in [("GloveR", -1.0), ("GloveL", 1.0)]:
        palm = create_bevel_box(f"{side_name}_Palm", (0.0, 0.0, 0.0), (0.062, 0.084, 0.072), mat_glove, 0.016, 3)
        fingers = create_bevel_box(f"{side_name}_Fingers", (sx * 0.008, -0.026, 0.024), (0.054, 0.052, 0.028), mat_glove, 0.010, 2, (20, 0, 0))
        thumb = create_bevel_box(f"{side_name}_Thumb", (sx * 0.030, 0.008, 0.036), (0.024, 0.048, 0.024), mat_glove, 0.008, 2, (0, sx * -20, 0))
        bpy.ops.object.select_all(action="DESELECT")
        for p in (palm, fingers, thumb):
            p.select_set(True)
        bpy.context.view_layer.objects.active = palm
        bpy.ops.object.join()
        palm.name = side_name
        arm_objs.append(palm)

    return arm_objs


def main():
    # 1. Build & export soldier_body.glb
    clear_scene()
    mat_uniform = make_material("MatUniform", (0.28, 0.33, 0.27), metallic=0.0, roughness=0.85)
    mat_gear = make_material("MatGear", (0.18, 0.20, 0.17), metallic=0.05, roughness=0.72)
    mat_skin = make_material("MatSkin", (0.55, 0.42, 0.34), metallic=0.0, roughness=0.88)
    mat_boot = make_material("MatBoot", (0.075, 0.070, 0.065), metallic=0.05, roughness=0.85)
    mat_goggle = make_material("MatGoggle", (0.03, 0.035, 0.04), metallic=0.65, roughness=0.14)
    mat_metal = make_material("MatMetal", (0.12, 0.12, 0.13), metallic=0.55, roughness=0.45)

    objs = []
    objs.append(build_torso_and_pelvis(mat_uniform))
    objs.append(build_leg(-1.0, mat_uniform))
    objs.append(build_leg(1.0, mat_uniform))
    objs.extend(build_boot(-1.0, mat_boot))
    objs.extend(build_boot(1.0, mat_boot))
    objs.extend(build_head_and_helmet(mat_skin, mat_gear, mat_goggle, mat_metal))
    objs.extend(build_tactical_gear(mat_gear, mat_metal, mat_uniform))

    arm_obj = create_armature()
    body_obj = join_and_skin(objs, arm_obj)
    # 顶点 AO：缝里、装备与身体的接触处会自然变暗（Godot 端开
    # vertex_color_use_as_albedo 才会生效，所以这里必须烘）。
    add_vertex_colors(body_obj)
    bake_ao(body_obj, rays=16, max_dist=0.30, strength=0.62)

    body_path = os.path.join(OUT_DIR, "soldier_body.glb")
    bpy.ops.export_scene.gltf(
        filepath=body_path,
        export_format="GLB",
        export_yup=True,
        export_apply=True,
        export_materials="EXPORT",
        # 顶点色必须显式导出：默认按材质名找颜色层，我们的层叫 "Col"。
        export_vertex_color="ACTIVE",
        export_all_vertex_colors=True,
    )
    print("Exported:", body_path)

    # 2. Build & export soldier_arms.glb
    clear_scene()
    mat_uniform = make_material("MatUniform", (0.28, 0.33, 0.27), metallic=0.0, roughness=0.85)
    mat_glove = make_material("MatGlove", (0.085, 0.080, 0.075), metallic=0.0, roughness=0.80)
    arm_objs = build_arm_parts(mat_uniform, mat_glove)
    # 手臂是单位长度网格（运行时按肘距缩放 Y），烘 AO 没有意义，
    # 反而会在圆柱上留下一圈圈脏斑。只补一层白顶点色就够了。
    for obj in arm_objs:
        add_vertex_colors(obj)

    arms_path = os.path.join(OUT_DIR, "soldier_arms.glb")
    bpy.ops.export_scene.gltf(
        filepath=arms_path,
        export_format="GLB",
        export_yup=True,
        export_apply=True,
        export_materials="EXPORT",
        # 顶点色必须显式导出：默认按材质名找颜色层，我们的层叫 "Col"。
        export_vertex_color="ACTIVE",
        export_all_vertex_colors=True,
    )
    print("Exported:", arms_path)


if __name__ == "__main__":
    main()
