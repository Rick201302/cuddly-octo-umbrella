r"""生涯基地房间：用 Blender 生成整套室内视觉模型（glb）。

用法：
    "D:\software\Blender 5.3\blender.exe" --background --python tools/blender/gen_base_room.py
输出：assets/maps/models/base_room.glb

约定与 gen_props.py 一致：坐标全部用 Godot 口径 (x, y, z)，由 g2b() 换成 Blender 坐标；
只导出视觉，碰撞仍由 scripts/game/base_room.gd 负责，所以关键家具的包围盒必须和
base_room.gd 里的碰撞盒对齐（桌、椅、军火柜、医疗柜、侧柜、货架）。

房间：x ∈ [-6, 6]，z ∈ [-4.5, 4.5]，层高 3.2。
终端桌中心 (0, 0, -1.6)，椅子中心 (0, 0, -0.55)，军火柜 (-5.7, 0, -2.6)，
医疗柜 (5.7, 0, -2.6)，出生点 (0, 0, 3.4)。
"""
import bpy
import math
import os

ROOT = os.path.abspath(os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", ".."))
OUT = os.path.join(ROOT, "assets", "maps", "models")

PI = math.pi
HALF = PI * 0.5

MATS = {}
# ---------------------------------------------------------------- 共享调色板
# 建模代码原来给每件小物体单独定义材质颜色（139 个名字），join 只能按材质名合并，
# 结果导出 138 个节点/图元/材质。这里把它们归并为 16 个非自发光 + 8 个自发光材质，
# 颜色取同类物体的代表值；后续新增 mat() 名字必须在这里显式归类，避免材质数量失控。
MATERIAL_TO_PALETTE = {}
PALETTE_GROUPS = {
    "concrete_dark": ("floor_base", "floor_b", "ceiling",),
    "concrete_panel": ("floor_a", "floor_c", "wall_a", "wall_b", "wall_c", "pegboard",),
    "steel_dark": ("steel_dark", "desk_steel", "lamp_arm", "chair_steel", "gun_steel", "bench_tool", "monitor_shell", "pc_tower", "pc_top", "drawer_face", "bench_steel", "door_steel", "armory_body", "raven_plate",),
    "steel_galv": ("steel_galv", "coffee_steel", "tool_steel", "med_tray", "bench_top", "bench_peg", "bench_tray", "monitor_plate", "whiteboard_tray", "door_steel2",),
    "metal_gunmetal": ("lamp_shade", "grille", "panel_face", "lamp_cone", "armory_edge", "rack_frame", "hook", "bin", "bin_rim", "ext_bracket", "clock_rim", "poster_frame",),
    "polymer_black": ("rubber", "mouse", "keyboard", "headset", "cable", "gun_poly", "monitor_vent", "toolbox_handle", "ext_hose", "bag_black", "map_ink", "board_ink",),
    "wood_dark": ("desk_wood", "coffee_wood", "cabinet_door", "crate_wood", "crate_edge", "cable_spool", "rack_deck",),
    "fabric_olive": ("radio", "radio_face", "helmet", "vest", "helmet2", "duffel", "duffel_strap", "duffel_handle", "hanging_vest", "hanging_helmet", "ammo_can", "ammo_lid", "poster_a",),
    "paint_white": ("med_edge", "med_white", "med_plate", "coffee_white", "clock_face", "poster_ink", "firstaid_white", "menu_chalk", "whiteboard",),
    "paper_beige": ("breaker", "mug", "paper", "tape", "keypad_key", "map_paper", "med_body", "med_iv", "med_bottle",),
    "sand_khaki": ("med_khaki", "cardboard", "poster_b", "crate_stencil", "sandbag",),
    "glass_teal": ("med_glass", "glass_clear", "bench_vice", "gas_bottle", "armory_plate",),
    "red_oxide": ("med_red", "map_mark", "board_mark", "extinguisher", "firstaid_red", "toolbox", "oil_drum", "drum_rib", "bench_case",),
    "amber_brass": ("paint_yellow", "brass",),
    "utility_dark": ("seam", "desk_edge", "mousepad", "coffee_side", "coffee_body", "bench_cable", "menu_slate", "rug", "rug_edge", "chair_fabric", "chair_fabric2",),
    "glass_black": ("screen_glass", "coffee_black", "pen", "antenna",),
    "emit_light_panel": ("light_panel",),
    "emit_bulb_warm": ("bulb_warm",),
    "emit_desk_lamp": ("desk_lamp_glow",),
    "emit_pc_led": ("pc_led",),
    "emit_armory_led": ("armory_led",),
    "emit_med_led": ("med_led",),
    "emit_raven_led": ("raven_led",),
    "emit_exit_green": ("exit_green",),
}
for _palette, _names in PALETTE_GROUPS.items():
    for _name in _names:
        assert _name not in MATERIAL_TO_PALETTE, "材质重复归类: " + _name
        MATERIAL_TO_PALETTE[_name] = _palette

# 调色板: (基础色, metal, rough, 自发光色, 发光强度)
PALETTE_STYLES = {
    "concrete_dark": ([0.205,0.205,0.21], 0, 0.95, None, 0),
    "concrete_panel": ([0.295,0.294,0.292], 0, 0.9, None, 0),
    "steel_dark": ([0.085,0.09,0.1], 0.85, 0.4, None, 0),
    "steel_galv": ([0.39,0.41,0.43], 0.9, 0.35, None, 0),
    "metal_gunmetal": ([0.16,0.17,0.17], 0.68, 0.46, None, 0),
    "polymer_black": ([0.06,0.062,0.07], 0.03, 0.72, None, 0),
    "wood_dark": ([0.23,0.165,0.105], 0, 0.75, None, 0),
    "fabric_olive": ([0.2,0.22,0.18], 0.05, 0.88, None, 0),
    "paint_white": ([0.79,0.8,0.77], 0.03, 0.4, None, 0),
    "paper_beige": ([0.57,0.57,0.55], 0.1, 0.5, None, 0),
    "sand_khaki": ([0.42,0.36,0.25], 0, 0.88, None, 0),
    "glass_teal": ([0.27,0.35,0.32], 0.25, 0.25, None, 0),
    "red_oxide": ([0.47,0.105,0.09], 0.3, 0.48, None, 0),
    "amber_brass": ([0.59,0.46,0.12], 0.25, 0.38, None, 0),
    "utility_dark": ([0.105,0.1,0.085], 0, 0.88, None, 0),
    "glass_black": ([0.02,0.025,0.03], 0.3, 0.1, None, 0),
    "emit_light_panel": ([0.92,0.95,1], 0, 0.4, [0.9,0.95,1], 6),
    "emit_bulb_warm": ([1,0.86,0.62], 0, 0.4, [1,0.8,0.52], 8),
    "emit_desk_lamp": ([1,0.9,0.7], 0, 0.4, [1,0.82,0.55], 5),
    "emit_pc_led": ([0.3,1,0.45], 0, 0.3, [0.3,1,0.45], 6),
    "emit_armory_led": ([0.25,1,0.4], 0, 0.4, [0.25,1,0.4], 5),
    "emit_med_led": ([0.85,0.92,1], 0, 0.4, [0.85,0.92,1], 4.5),
    "emit_raven_led": ([0.3,0.8,1], 0, 0.4, [0.3,0.8,1], 4),
    "emit_exit_green": ([0.35,1,0.45], 0, 0.4, [0.35,1,0.45], 5),
}
PALETTE_MATERIALS = {}


def g2b(v):
    return (v[0], -v[2], v[1])


def g2b_size(s):
    return (s[0], s[2], s[1])


def mat(name, color, metal=0.0, rough=0.8, emit=None, strength=0.0):
    """返回共享调色板里的材质；color/metal/rough/emit 仅为历史调用保留，不再逐个建材质。"""
    if name in MATS:
        return MATS[name]
    palette = MATERIAL_TO_PALETTE.get(name)
    if palette is None:
        raise KeyError("材质 %r 未归类到调色板，请在 PALETTE_GROUPS 中显式分配" % (name,))
    m = PALETTE_MATERIALS.get(palette)
    if m is None:
        pcolor, pmetal, prough, pemit, pstrength = PALETTE_STYLES[palette]
        m = bpy.data.materials.new(palette)
        m.use_nodes = True
        b = m.node_tree.nodes.get("Principled BSDF")
        b.inputs["Base Color"].default_value = (pcolor[0], pcolor[1], pcolor[2], 1.0)
        b.inputs["Metallic"].default_value = pmetal
        b.inputs["Roughness"].default_value = prough
        if pemit is not None:
            b.inputs["Emission Color"].default_value = (pemit[0], pemit[1], pemit[2], 1.0)
            b.inputs["Emission Strength"].default_value = pstrength
        m.diffuse_color = (pcolor[0], pcolor[1], pcolor[2], 1.0)
        m.metallic = pmetal
        m.roughness = prough
        PALETTE_MATERIALS[palette] = m
    MATS[name] = m
    return m


def box(size, loc, material, rot=(0.0, 0.0, 0.0), bevel=0.0, name=""):
    bpy.ops.mesh.primitive_cube_add(size=1.0, location=g2b(loc), rotation=rot)
    o = bpy.context.active_object
    o.name = name or "box"
    o.scale = g2b_size(size)
    bpy.ops.object.transform_apply(location=False, rotation=False, scale=True)
    if bevel > 0.0:
        mod = o.modifiers.new("Bevel", "BEVEL")
        mod.width = bevel
        mod.segments = 2
        bpy.ops.object.modifier_apply(modifier=mod.name)
    o.data.materials.append(material)
    return o


def cyl(radius, depth, loc, material, rot=(0.0, 0.0, 0.0), verts=20, name=""):
    bpy.ops.mesh.primitive_cylinder_add(vertices=verts, radius=radius, depth=depth,
                                        location=g2b(loc), rotation=rot)
    o = bpy.context.active_object
    o.name = name or "cyl"
    o.data.materials.append(material)
    return o


def sphere(radius, loc, material, scale=(1.0, 1.0, 1.0), name=""):
    bpy.ops.mesh.primitive_uv_sphere_add(segments=20, ring_count=12, radius=radius,
                                         location=g2b(loc))
    o = bpy.context.active_object
    o.name = name or "sphere"
    o.scale = (scale[0], scale[2], scale[1])
    bpy.ops.object.transform_apply(location=False, rotation=False, scale=True)
    o.data.materials.append(material)
    return o


def torus(major, minor, loc, material, rot=(0.0, 0.0, 0.0), name=""):
    bpy.ops.mesh.primitive_torus_add(major_radius=major, minor_radius=minor,
                                     major_segments=20, minor_segments=8,
                                     location=g2b(loc), rotation=rot)
    o = bpy.context.active_object
    o.name = name or "torus"
    o.data.materials.append(material)
    return o


def cone(r_bottom, r_top, depth, loc, material, rot=(0.0, 0.0, 0.0), verts=24, name=""):
    bpy.ops.mesh.primitive_cone_add(vertices=verts, radius1=r_bottom, radius2=r_top,
                                    depth=depth, location=g2b(loc), rotation=rot)
    o = bpy.context.active_object
    o.name = name or "cone"
    o.data.materials.append(material)
    return o


def tube(points, radius, material, name="", bevel_res=1, res_u=3):
    """沿 Godot 坐标点列生成圆管（曲线转网格），用于明装走线、软管、支撑杆。"""
    cu = bpy.data.curves.new(name or "tube", 'CURVE')
    cu.dimensions = '3D'
    cu.bevel_depth = radius
    cu.bevel_resolution = bevel_res
    cu.resolution_u = res_u
    cu.use_fill_caps = True
    sp = cu.splines.new('BEZIER')
    sp.bezier_points.add(len(points) - 1)
    for bp, p in zip(sp.bezier_points, points):
        bp.co = g2b(p)
        bp.handle_left_type = 'AUTO'
        bp.handle_right_type = 'AUTO'
    o = bpy.data.objects.new(name or "tube", cu)
    bpy.context.scene.collection.objects.link(o)
    bpy.ops.object.select_all(action='DESELECT')
    o.select_set(True)
    bpy.context.view_layer.objects.active = o
    bpy.ops.object.convert(target='MESH')
    o = bpy.context.active_object
    o.data.materials.append(material)
    return o


# 实体字贴合方向：front = 朝 +Z（z=-4.5 那面墙的室内面），back = 朝 -Z，以此类推。
TEXT_ROT = {
    "front": (HALF, 0.0, 0.0),
    "back": (HALF, 0.0, PI),
    "left": (HALF, 0.0, HALF),
    "right": (HALF, 0.0, -HALF),
    "floor": (0.0, 0.0, 0.0),
    "floor_door": (0.0, 0.0, PI),
}


def text3d(body, size, loc, face, material, extrude=0.004, name="label", res_u=2):
    """贴合墙面/牌面的实体字（Blender 内置字体），导出前转网格并按材质合批。"""
    cu = bpy.data.curves.new(name, 'FONT')
    cu.body = body
    cu.size = size
    cu.extrude = extrude
    cu.resolution_u = res_u
    cu.align_x = 'CENTER'
    cu.align_y = 'CENTER'
    cu.space_character = 1.05
    o = bpy.data.objects.new(name, cu)
    bpy.context.scene.collection.objects.link(o)
    o.location = g2b(loc)
    o.rotation_euler = TEXT_ROT[face]
    bpy.ops.object.select_all(action='DESELECT')
    o.select_set(True)
    bpy.context.view_layer.objects.active = o
    bpy.ops.object.convert(target='MESH')
    o = bpy.context.active_object
    o.data.materials.append(material)
    return o


def reset():
    bpy.ops.wm.read_factory_settings(use_empty=True)
    MATS.clear()
    PALETTE_MATERIALS.clear()


# ---------------------------------------------------------------- 房间外壳

def build_shell():
    floor_base = mat("floor_base", (0.20, 0.20, 0.205), rough=0.95)
    floor_a = mat("floor_a", (0.27, 0.27, 0.275), rough=0.92)
    floor_b = mat("floor_b", (0.245, 0.245, 0.25), rough=0.93)
    floor_c = mat("floor_c", (0.295, 0.292, 0.285), rough=0.9)
    wall_a = mat("wall_a", (0.315, 0.315, 0.31), rough=0.9)
    wall_b = mat("wall_b", (0.285, 0.287, 0.288), rough=0.9)
    wall_c = mat("wall_c", (0.34, 0.335, 0.325), rough=0.88)
    seam = mat("seam", (0.10, 0.10, 0.105), rough=0.95)
    steel = mat("steel_dark", (0.085, 0.088, 0.095), metal=0.85, rough=0.42)
    galv = mat("steel_galv", (0.42, 0.44, 0.46), metal=1.0, rough=0.35)
    ceil = mat("ceiling", (0.23, 0.23, 0.235), rough=0.95)

    # 地面：底板 + 1.5 米见方的水泥地砖（留 1.5cm 缝露出底板）
    box((12.2, 0.2, 9.2), (0.0, -0.1, 0.0), floor_base, name="floor_base")
    tiles = [floor_a, floor_b, floor_c]
    nx, nz = 8, 6
    for ix in range(nx):
        for iz in range(nz):
            x = -6.0 + 1.5 * ix + 0.75
            z = -4.5 + 1.5 * iz + 0.75
            box((1.485, 0.02, 1.485), (x, 0.011, z), tiles[(ix * 3 + iz) % 3],
                name="floor_tile")
    # 地面安全线：从军火柜到门口的一道旧黄漆
    yellow = mat("paint_yellow", (0.62, 0.47, 0.10), rough=0.85)
    box((0.10, 0.004, 5.2), (-4.55, 0.026, 0.9), yellow, name="floor_line")
    box((2.2, 0.004, 0.10), (-3.5, 0.026, 3.45), yellow, name="floor_line")

    # 周边深色收边带（把地砖与墙脚收口）、检修地井、通道导向虚线
    for sx in (-1.0, 1.0):
        box((0.22, 0.006, 8.50), (sx * 5.86, 0.025, 0.0), seam, name="floor_border_x")
    for sz in (-1.0, 1.0):
        box((11.50, 0.006, 0.22), (0.0, 0.025, sz * 4.36), seam, name="floor_border_z")
    hx, hz = 2.95, 2.45
    box((0.78, 0.006, 0.56), (hx, 0.024, hz), steel, name="floor_hatch_frame")
    box((0.70, 0.008, 0.48), (hx, 0.025, hz), galv, name="floor_hatch_plate")
    for dx in (-0.32, 0.32):
        for dz in (-0.21, 0.21):
            box((0.03, 0.01, 0.03), (hx + dx, 0.030, hz + dz), steel, name="hatch_bolt")
    for dx in (-0.16, 0.16):
        box((0.12, 0.01, 0.035), (hx + dx, 0.030, hz), steel, name="hatch_handle")
    for z in (1.95, 2.50, 3.05):
        box((0.075, 0.004, 0.30), (0.0, 0.026, z), yellow, name="guide_dash")
    # 卷帘门口的黄黑警示条纹（贴地薄片）
    for i in range(7):
        box((0.085, 0.004, 0.24), (3.20 - 0.75 + i * 0.25, 0.026, 4.18), yellow,
            rot=(0.0, 0.0, 0.62), name="threshold_stripe")

    # 墙：1.5 米一块的预制板；下墙做深色墙裙 + 镀锌腰线，竖缝立柱代替旧横缝
    walls = [wall_a, wall_b, wall_c]
    # 左右墙（法线沿 X）
    for side in (-1.0, 1.0):
        for iz in range(6):
            z = -4.5 + 1.5 * iz + 0.75
            box((0.22, 3.2, 1.49), (side * 6.11, 1.6, z), walls[iz % 3],
                name="wall_x")
        box((0.022, 0.88, 8.94), (side * 5.989, 0.56, 0.0), floor_base, name="wainscot_x")
        box((0.05, 0.05, 8.96), (side * 5.965, 1.03, 0.0), galv, name="dado_rail_x")
        box((0.16, 0.10, 9.0), (side * 6.06, 0.05, 0.0), steel, name="baseboard")
        box((0.16, 0.10, 9.0), (side * 6.06, 3.15, 0.0), steel, name="cornice")
        for iz in range(1, 6):
            z = -4.5 + 1.5 * iz
            # 左墙 z=3.0 有挂钩、右墙 z=1.5 有挂钟，这两处不立竖缝条
            if (side < 0 and abs(z - 3.0) < 0.1) or (side > 0 and abs(z - 1.5) < 0.1):
                continue
            box((0.03, 2.00, 0.045), (side * 5.985, 2.055, z), seam, name="wall_mullion_x")
            box((0.012, 0.026, 0.026), (side * 5.939, 1.03, z), steel, name="rail_bolt")
    # 前后墙（法线沿 Z）
    for side in (-1.0, 1.0):
        for ix in range(8):
            x = -6.0 + 1.5 * ix + 0.75
            box((1.49, 3.2, 0.22), (x, 1.6, side * 4.61), walls[(ix + 1) % 3],
                name="wall_z")
        if side > 0:
            # 后墙在卷帘门洞 (x 2.2..4.2) 处断开墙裙与腰线
            box((8.20, 0.88, 0.022), (-1.90, 0.56, 4.489), floor_base, name="wainscot_z")
            box((1.80, 0.88, 0.022), (5.10, 0.56, 4.489), floor_base, name="wainscot_z")
            box((8.22, 0.05, 0.05), (-1.90, 1.03, 4.465), galv, name="dado_rail_z")
            box((1.82, 0.05, 0.05), (5.10, 1.03, 4.465), galv, name="dado_rail_z")
        else:
            box((12.0, 0.88, 0.022), (0.0, 0.56, -4.489), floor_base, name="wainscot_z")
            box((12.02, 0.05, 0.05), (0.0, 1.03, -4.465), galv, name="dado_rail_z")
        box((12.0, 0.10, 0.16), (0.0, 0.05, side * 4.56), steel, name="baseboard")
        box((12.0, 0.10, 0.16), (0.0, 3.15, side * 4.56), steel, name="cornice")
        for ix in range(1, 8):
            x = -6.0 + 1.5 * ix
            if side > 0 and 2.2 <= x <= 4.2:
                continue
            box((0.045, 2.00, 0.03), (x, 2.055, side * 4.485), seam, name="wall_mullion_z")
            box((0.026, 0.026, 0.012), (x, 1.03, side * 4.439), steel, name="rail_bolt")
    # 四角护角（竖直角钢 + 铆钉），把墙/顶/地交界框起来，也保护墙角不被蹭坏
    for sx in (-1.0, 1.0):
        for sz in (-1.0, 1.0):
            box((0.095, 2.92, 0.028), (sx * 5.947, 1.55, sz * 4.486), galv, name="corner_guard_wall")
            box((0.028, 2.92, 0.095), (sx * 5.986, 1.55, sz * 4.444), galv, name="corner_guard_side")
            for yy in (0.30, 1.02, 1.85, 2.55, 2.92):
                box((0.024, 0.024, 0.012), (sx * 5.947, yy, sz * 4.468), steel, name="corner_bolt")
                box((0.012, 0.024, 0.024), (sx * 5.968, yy, sz * 4.444), steel, name="corner_bolt")

    # 天花板 + 两道工字钢梁
    box((12.2, 0.2, 9.2), (0.0, 3.3, 0.0), ceil, name="ceiling")
    for z in (-2.4, 1.2):
        box((12.0, 0.28, 0.02), (0.0, 3.06, z), steel, name="beam_web")
        box((12.0, 0.02, 0.20), (0.0, 3.19, z), steel, name="beam_flange")
        box((12.0, 0.02, 0.20), (0.0, 2.93, z), steel, name="beam_flange")

    # 顶部管道：一根主管沿 X，两根细管沿 Z，都带吊卡
    cyl(0.115, 11.4, (0.0, 2.86, -3.6), galv, rot=(0.0, HALF, 0.0), name="duct")
    for x in (-4.6, -1.5, 1.6, 4.7):
        box((0.05, 0.22, 0.05), (x, 3.0, -3.6), steel, name="duct_hanger")
    for z in (0.2, 2.4):
        cyl(0.045, 8.6, (-4.9, 2.74, z), galv, rot=(HALF, 0.0, 0.0), name="pipe")
        for x in (-5.4, -2.6, 0.4):
            box((0.06, 0.03, 0.10), (x, 2.74, z), steel, name="pipe_clamp")
    # 线槽：贴着后墙绕一圈，把设备串起来
    box((9.6, 0.09, 0.06), (0.0, 2.55, 4.44), steel, name="cable_tray")
    box((0.09, 0.06, 3.4), (-5.96, 2.55, 2.3), steel, name="cable_tray")

    # 灯具：两套双管荧光灯，外壳 + 发光面板
    em_light = mat("light_panel", (0.92, 0.95, 1.0), rough=0.4,
                   emit=(0.90, 0.95, 1.0), strength=6.0)
    for x, z in ((0.0, -1.4), (0.0, 1.6), (0.0, 3.4)):
        box((1.35, 0.09, 0.30), (x, 2.98, z), steel, name="light_housing")
        box((1.24, 0.02, 0.22), (x, 2.93, z), em_light, name="light_panel")
        for sx in (-0.55, 0.55):
            cyl(0.011, 0.15, (x + sx, 3.11, z), steel, verts=8, name="light_rod")
        for sz in (-0.152, 0.152):
            box((1.35, 0.10, 0.018), (x, 2.975, z + sz), galv, name="light_rim")
        for sx in (-0.40, 0.0, 0.40):
            box((0.014, 0.012, 0.26), (x + sx, 2.905, z), galv, name="light_guard")

    # 两盏吊灯：位置和 base_room.gd 的 OmniLight 对齐
    shade = mat("lamp_shade", (0.16, 0.20, 0.17), metal=0.6, rough=0.45)
    em_bulb = mat("bulb_warm", (1.0, 0.86, 0.62), rough=0.4,
                  emit=(1.0, 0.80, 0.52), strength=8.0)
    for x, z in ((0.0, 0.4), (-3.2, -1.4)):
        cyl(0.012, 0.36, (x, 3.02, z), steel, verts=8, name="lamp_cord")
        cyl(0.055, 0.03, (x, 3.185, z), steel, verts=14, name="lamp_canopy")
        cone(0.27, 0.105, 0.17, (x, 2.75, z), shade, verts=24, name="lamp_shade")
        torus(0.27, 0.011, (x, 2.666, z), shade, name="lamp_rim")
        cyl(0.245, 0.012, (x, 2.660, z), em_bulb, verts=20, name="lamp_diffuser")
        cyl(0.035, 0.05, (x, 2.70, z), steel, verts=12, name="lamp_socket")
        sphere(0.048, (x, 2.62, z), em_bulb, name="lamp_bulb")

    # 通风口（前墙高处）与配电箱（后墙）
    grille = mat("grille", (0.12, 0.13, 0.14), metal=0.7, rough=0.5)
    box((1.0, 0.55, 0.06), (-3.4, 2.55, -4.48), grille, name="vent")
    for i in range(6):
        box((0.92, 0.035, 0.02), (-3.4, 2.30 + i * 0.085, -4.46), steel, name="vent_slat")
    box((0.52, 0.72, 0.09), (-0.2, 1.72, 4.46), steel, name="panel")
    box((0.44, 0.62, 0.02), (-0.2, 1.72, 4.40), mat("panel_face", (0.20, 0.21, 0.22),
        metal=0.5, rough=0.5), name="panel_face")
    for i in range(6):
        box((0.34, 0.045, 0.02), (-0.2, 1.48 + i * 0.09, 4.38),
            mat("breaker", (0.55, 0.55, 0.52), rough=0.6), name="breaker")
    # 墙脚检修口与穿墙套管
    box((0.42, 0.30, 0.03), (4.9, 0.32, -4.47), grille, name="hatch")
    for z in (-2.9, 1.8):
        cyl(0.16, 0.26, (-5.98, 1.0, z), steel, rot=(0.0, HALF, 0.0), name="wall_sleeve")


# ---------------------------------------------------------------- 终端桌与椅子

def build_desk():
    wood = mat("desk_wood", (0.26, 0.185, 0.115), rough=0.55)
    wood_edge = mat("desk_edge", (0.16, 0.115, 0.07), rough=0.5)
    steel = mat("desk_steel", (0.10, 0.105, 0.11), metal=0.85, rough=0.38)
    rubber = mat("rubber", (0.035, 0.035, 0.038), rough=0.95)
    paper = mat("paper", (0.52, 0.51, 0.46), rough=0.92)
    screen_mat = mat("screen_glass", (0.02, 0.02, 0.025), metal=0.3, rough=0.08)

    # 桌面 + 前沿包边；桌腿用方管，脚下有可调脚杯
    box((2.62, 0.055, 0.98), (0.0, 0.745, -1.62), wood, bevel=0.008, name="desk_top")
    box((2.64, 0.018, 0.03), (0.0, 0.712, -1.13), wood_edge, name="desk_edge")
    for sx in (-1.24, 1.24):
        for sz in (-2.03, -1.21):
            box((0.055, 0.72, 0.055), (sx, 0.36, sz), steel, name="desk_leg")
            box((0.085, 0.02, 0.085), (sx, 0.01, sz), steel, name="desk_foot")
    box((2.5, 0.05, 0.05), (0.0, 0.20, -1.22), steel, name="desk_brace")
    # 挡板与桌下线槽
    box((2.50, 0.34, 0.03), (0.0, 0.52, -2.04), steel, name="desk_modesty")
    box((2.30, 0.07, 0.16), (0.0, 0.665, -1.95), steel, name="desk_tray")

    # 右侧抽屉柜：三层抽屉，拉手是横条
    box((0.52, 0.64, 0.86), (1.10, 0.32, -1.90), steel, bevel=0.006, name="drawer_body")
    for i in range(3):
        box((0.46, 0.17, 0.02), (1.10, 0.12 + i * 0.215, -1.585),
            mat("drawer_face", (0.14, 0.145, 0.15), metal=0.6, rough=0.42),
            name="drawer_face")
        box((0.20, 0.018, 0.025), (1.10, 0.20 + i * 0.215, -1.565), steel, name="drawer_handle")

    # 显示器外壳（真屏幕由 raven_monitor.gd 画）：四边包框 + 背板 + 支架
    monitor = mat("monitor_shell", (0.085, 0.088, 0.098), metal=0.45, rough=0.38)
    box((2.14, 0.075, 0.07), (0.0, 2.045, -1.60), monitor, name="monitor_bezel_top")
    box((2.14, 0.075, 0.07), (0.0, 0.835, -1.60), monitor, name="monitor_bezel_bottom")
    for sx in (-1.06, 1.06):
        box((0.065, 1.285, 0.07), (sx, 1.44, -1.60), monitor, name="monitor_bezel_side")
    box((2.10, 1.22, 0.03), (0.0, 1.44, -1.70), screen_mat, name="monitor_back")
    box((0.42, 0.34, 0.05), (0.0, 1.42, -1.73), monitor, name="vesa_plate")
    # 背面散热槽与铭牌，走近绕到桌后也不是一块黑板
    for i in range(8):
        box((0.92, 0.032, 0.014), (0.0, 1.02 + i * 0.075, -1.748),
            mat("monitor_vent", (0.035, 0.037, 0.040), rough=0.75), name="monitor_vent")
    box((0.30, 0.09, 0.014), (0.0, 0.90, -1.748),
        mat("monitor_plate", (0.32, 0.34, 0.36), metal=0.6, rough=0.4), name="monitor_plate")
    # 显示器底架：一条横梁 + 两个立柱，落在桌面上
    box((1.10, 0.04, 0.20), (0.0, 0.775, -1.70), monitor, bevel=0.005, name="monitor_foot")
    for sx in (-0.38, 0.38):
        box((0.05, 0.22, 0.05), (sx, 0.90, -1.70), monitor, name="monitor_post")

    # 显示器背面：加强框、检修盖、品牌字、斜撑与线束（绕到桌后不再是一块黑板）
    gv = mat("steel_galv", (0.39, 0.41, 0.43), metal=0.9, rough=0.35)
    for yy in (0.845, 2.035):
        box((2.14, 0.05, 0.03), (0.0, yy, -1.72), monitor, name="monitor_back_frame")
    for sx in (-1.045, 1.045):
        box((0.05, 1.23, 0.03), (sx, 1.44, -1.72), monitor, name="monitor_back_frame")
    box((0.56, 0.26, 0.02), (0.0, 1.81, -1.735), monitor, name="monitor_service_plate")
    text3d("RAVEN", 0.065, (0.0, 1.815, -1.751), "back", gv, extrude=0.003,
           name="label_raven_back")
    for sx in (-0.24, 0.24):
        cyl(0.012, 0.012, (sx, 1.81, -1.747), gv, rot=(HALF, 0.0, 0.0), verts=8,
            name="service_screw")
    for sx in (-1.0, 1.0):
        tube([(sx * 0.62, 0.79, -1.90), (sx * 0.58, 0.93, -1.86), (sx * 0.42, 1.23, -1.76)],
             0.016, monitor, name="monitor_brace")
    tube([(0.16, 1.00, -1.753), (0.24, 0.86, -1.82), (0.42, 0.79, -1.88),
          (0.68, 0.79, -1.88), (0.82, 0.73, -1.94), (0.86, 0.48, -1.96)],
         0.013, mat("cable", (0.045, 0.045, 0.05), rough=0.85), name="monitor_cable")

    # 键盘 / 鼠标垫 / 鼠标
    kb = mat("keyboard", (0.075, 0.078, 0.085), rough=0.6)
    box((0.46, 0.028, 0.16), (0.0, 0.788, -1.36), kb, bevel=0.004, name="keyboard")
    for row in range(4):
        box((0.42, 0.008, 0.024), (0.0, 0.804, -1.415 + row * 0.038), rubber, name="key_row")
    box((0.30, 0.006, 0.24), (0.42, 0.772, -1.38),
        mat("mousepad", (0.10, 0.11, 0.12), rough=0.95), name="mousepad")
    sphere(0.045, (0.42, 0.805, -1.38),
           mat("mouse", (0.09, 0.09, 0.10), rough=0.55), scale=(1.0, 0.55, 0.72), name="mouse")

    # 台灯：整盏放在显示器左后方，灯头朝桌面。灯罩横向范围必须留在屏幕外，
    # 否则坐姿时灯罩会挡在画面左缘，看起来像穿进终端屏里。
    lamp_steel = mat("lamp_arm", (0.14, 0.14, 0.15), metal=0.9, rough=0.35)
    box((0.20, 0.02, 0.16), (-1.20, 0.782, -1.95), lamp_steel, name="lamp_base")
    box((0.03, 0.52, 0.03), (-1.20, 1.04, -1.95), lamp_steel, name="lamp_arm")
    box((0.03, 0.20, 0.03), (-1.20, 1.28, -1.86), lamp_steel, rot=(-0.5, 0.0, 0.0),
        name="lamp_arm2")
    em_lamp = mat("desk_lamp_glow", (1.0, 0.9, 0.7), rough=0.4,
                  emit=(1.0, 0.82, 0.55), strength=5.0)
    cyl(0.10, 0.12, (-1.20, 1.34, -1.78), mat("lamp_cone", (0.12, 0.13, 0.12), metal=0.6,
        rough=0.4), name="lamp_shade")
    cyl(0.088, 0.02, (-1.20, 1.29, -1.78), em_lamp, name="lamp_glow")

    # 桌面陈设：杯子、笔记本、笔、弹药盒、电台、耳机、散落纸张
    mug = mat("mug", (0.55, 0.54, 0.50), rough=0.4)
    cyl(0.043, 0.10, (-0.55, 0.80, -1.33), mug, verts=16, name="mug")
    torus(0.035, 0.010, (-0.505, 0.80, -1.33), mug, rot=(HALF, 0.0, 0.0), name="mug_handle")
    box((0.22, 0.018, 0.16), (-0.98, 0.785, -1.42), paper, rot=(0.0, 0.0, -0.18),
        name="notebook")
    cyl(0.006, 0.14, (-0.90, 0.795, -1.36), mat("pen", (0.08, 0.08, 0.10), rough=0.4),
        rot=(HALF, 0.0, 0.5), name="pen")
    box((0.26, 0.15, 0.18), (-1.14, 0.83, -1.92),
        mat("ammo_can", (0.20, 0.23, 0.14), metal=0.5, rough=0.55), bevel=0.008,
        name="ammo_can")
    box((0.20, 0.02, 0.03), (-1.14, 0.905, -1.92),
        mat("ammo_lid", (0.16, 0.19, 0.11), metal=0.5, rough=0.5), name="ammo_handle")
    # 便携电台
    radio = mat("radio", (0.10, 0.11, 0.10), rough=0.6)
    box((0.26, 0.14, 0.20), (1.12, 0.83, -2.02), radio, bevel=0.01, name="radio")
    box((0.20, 0.10, 0.02), (1.12, 0.90, -2.02), mat("radio_face", (0.18, 0.20, 0.17),
        rough=0.5), name="radio_face")
    cyl(0.028, 0.035, (1.20, 0.86, -2.05), steel, rot=(HALF, 0.0, 0.0), name="radio_knob")
    cyl(0.006, 0.34, (1.18, 1.06, -2.06),
        mat("antenna", (0.05, 0.05, 0.05), rough=0.4), name="antenna")
    # 耳机挂架
    box((0.05, 0.30, 0.05), (0.86, 0.90, -2.00), steel, name="headset_stand")
    torus(0.075, 0.012, (0.86, 1.07, -1.98),
          mat("headset", (0.07, 0.07, 0.08), rough=0.7), rot=(HALF, 0.0, 0.0), name="headset")
    # 纸张
    for i, (px, pz, yaw) in enumerate(((-0.30, -1.72, 0.20), (0.58, -1.95, -0.35),
                                       (0.92, -1.62, 0.55))):
        box((0.21, 0.004, 0.29), (px, 0.776 + i * 0.002, pz), paper,
            rot=(0.0, 0.0, yaw), name="sheet")

    # 桌面陈设：文件托盘（三本立起的资料夹）、笔筒、三本手册
    box((0.30, 0.02, 0.22), (-0.72, 0.787, -1.92), mat("desk_edge", (0.10, 0.10, 0.09), rough=0.7),
        name="doc_tray")
    for i, fm in enumerate((mat("paper", (0.52, 0.51, 0.46), rough=0.92), mat("toolbox", (0.42, 0.13, 0.09), rough=0.55),
                            mat("duffel", (0.17, 0.18, 0.13), rough=0.95))):
        box((0.22, 0.24, 0.018), (-0.72, 0.905, -1.995 + i * 0.024), fm, bevel=0.004,
            name="folder")
    cyl(0.045, 0.09, (0.80, 0.8175, -1.25), steel, verts=14, name="pen_cup")
    for i in range(3):
        cyl(0.006, 0.15, (0.785 + i * 0.012, 0.885, -1.25 + i * 0.008), mat("pen", (0.08, 0.08, 0.10), rough=0.4),
            rot=(0.16 - i * 0.1, 0.0, 0.22 - i * 0.15), verts=6, name="desk_pen")
    for i, (py, pw, pd, pm) in enumerate(((0.791, 0.24, 0.17, mat("toolbox", (0.42, 0.13, 0.09), rough=0.55)),
                                           (0.822, 0.22, 0.16, mat("paper", (0.52, 0.51, 0.46), rough=0.92)),
                                           (0.850, 0.21, 0.15, mat("armory_edge", (0.14, 0.15, 0.14), metal=0.7, rough=0.4)))):
        box((pw, 0.030, pd), (-0.70 + i * 0.015, py, -1.70), pm, rot=(0.0, 0.0, 0.08 - i * 0.06),
            name="manual")
    cyl(0.035, 0.010, (0.70, 0.775, -2.06), mat("seam", (0.10, 0.10, 0.09), rough=0.7), verts=12, name="desk_grommet")

    # 桌下主机与走线
    box((0.22, 0.46, 0.44), (0.86, 0.24, -1.92),
        mat("pc_tower", (0.07, 0.075, 0.08), metal=0.5, rough=0.45), bevel=0.006,
        name="pc_tower")
    box((0.20, 0.03, 0.42), (0.86, 0.47, -1.92),
        mat("pc_top", (0.10, 0.105, 0.11), metal=0.6, rough=0.4), name="pc_top")
    led = mat("pc_led", (0.3, 1.0, 0.45), rough=0.3, emit=(0.3, 1.0, 0.45), strength=6.0)
    cyl(0.008, 0.01, (0.86, 0.30, -1.695), led, rot=(HALF, 0.0, 0.0), name="pc_led")
    for i in range(3):
        cyl(0.012, 0.012, (0.86, 0.38 - i * 0.05, -1.695), steel,
            rot=(HALF, 0.0, 0.0), name="port")
    cable = mat("cable", (0.045, 0.045, 0.05), rough=0.85)
    cyl(0.016, 1.15, (0.86, 0.03, -1.36), cable, rot=(HALF, 0.0, 0.0), name="cable")
    cyl(0.010, 0.95, (0.70, 0.03, -1.55), cable, rot=(HALF, 0.0, 0.35), name="cable")
    # 桌下 UPS（带状态灯与散热缝）
    box((0.26, 0.22, 0.26), (0.50, 0.11, -1.90), mat("pc_top", (0.10, 0.105, 0.11), metal=0.6, rough=0.4), bevel=0.008, name="ups")
    box((0.06, 0.014, 0.006), (0.46, 0.18, -1.766), led, name="ups_led")
    for i in range(3):
        box((0.13, 0.010, 0.006), (0.50, 0.15 - i * 0.032, -1.766), steel, name="ups_vent")



def build_chair():
    fabric = mat("chair_fabric", (0.11, 0.115, 0.105), rough=0.95)
    fabric2 = mat("chair_fabric2", (0.085, 0.09, 0.085), rough=0.95)
    steel = mat("chair_steel", (0.10, 0.10, 0.11), metal=0.85, rough=0.35)
    rubber = mat("rubber", (0.035, 0.035, 0.038), rough=0.95)
    # 五星脚 + 脚轮
    for i in range(5):
        yaw = i * (2.0 * PI / 5.0)
        box((0.26, 0.035, 0.05), (0.0, 0.10, -0.55), steel, rot=(0.0, 0.0, yaw),
            name="chair_star")
        ex = math.sin(yaw) * 0.27
        ez = math.cos(yaw) * 0.27
        sphere(0.032, (ex, 0.035, -0.55 + ez), rubber, name="caster")
    cyl(0.028, 0.22, (0.0, 0.20, -0.55), steel, name="gas_lift")
    box((0.06, 0.05, 0.10), (0.0, 0.12, -0.55), steel, name="lift_base")
    cyl(0.09, 0.06, (0.0, 0.115, -0.55), steel, verts=16, name="chair_hub")
    cyl(0.052, 0.15, (0.0, 0.255, -0.55), steel, verts=14, name="lift_sleeve")
    # 坐垫 / 靠背（微微后仰，和玩家坐姿对齐）
    box((0.50, 0.085, 0.47), (0.0, 0.455, -0.55), fabric, bevel=0.028, name="seat")
    for sx in (-0.14, 0.14):
        box((0.008, 0.004, 0.36), (sx, 0.499, -0.55), fabric2, name="seat_seam")
    box((0.40, 0.018, 0.018), (0.0, 0.435, -0.783), fabric2, name="seat_piping")
    box((0.48, 0.50, 0.085), (0.0, 0.78, -0.30), fabric, rot=(-0.10, 0.0, 0.0),
        bevel=0.026, name="back")
    box((0.44, 0.14, 0.05), (0.0, 1.02, -0.26), fabric2, rot=(-0.10, 0.0, 0.0),
        bevel=0.018, name="headrest")
    # 扶手
    for sx in (-0.31, 0.31):
        box((0.045, 0.26, 0.045), (sx, 0.55, -0.55), steel, rot=(0.0, 0.0, 0.0),
            name="arm_post")
        box((0.075, 0.04, 0.30), (sx, 0.68, -0.50), rubber, bevel=0.012, name="armrest")
        box((0.042, 0.045, 0.20), (sx, 0.635, -0.57), steel, name="arm_bracket")
    # 腰靠
    box((0.34, 0.16, 0.06), (0.0, 0.58, -0.32), fabric2, rot=(-0.10, 0.0, 0.0),
        bevel=0.02, name="lumbar")


# ---------------------------------------------------------------- 功能柜

def build_armory():
    """左墙军火柜：碰撞盒在 base_room.gd 是 0.55 × 2.1 × 2.2，中心 (-5.7, 1.05, -2.6)。"""
    body = mat("armory_body", (0.085, 0.095, 0.085), metal=0.55, rough=0.5)
    edge = mat("armory_edge", (0.14, 0.15, 0.14), metal=0.7, rough=0.4)
    gun = mat("gun_steel", (0.045, 0.045, 0.05), metal=0.9, rough=0.3)
    gun_poly = mat("gun_poly", (0.06, 0.06, 0.055), rough=0.6)
    em = mat("armory_led", (0.25, 1.0, 0.4), rough=0.4, emit=(0.25, 1.0, 0.4), strength=5.0)
    x0 = -5.70
    # 背板 / 顶底 / 两侧
    box((0.06, 2.10, 2.20), (x0 - 0.25, 1.05, -2.60), body, name="armory_back")
    for sx in (-1.0, 1.0):
        box((0.50, 0.06, 2.20), (x0, 2.07 if sx > 0 else 0.03, -2.60), edge, name="armory_top")
    for sz in (-1.10, 1.10):
        box((0.50, 2.10, 0.06), (x0, 1.05, -2.60 + sz), edge, name="armory_side")
    # 层板
    box((0.48, 0.05, 2.10), (x0, 0.84, -2.60), body, name="armory_shelf")
    box((0.48, 0.05, 2.10), (x0, 1.38, -2.60), body, name="armory_shelf")
    # 背板横轨 + 前框包边（门垛 / 顶檐 / 踢脚），柜体不再是一块平板
    for ry in (0.98, 1.46, 1.94):
        box((0.025, 0.05, 2.04), (x0 - 0.205, ry, -2.60), edge, name="armory_rail")
    for sz in (-1.085, 1.085):
        box((0.06, 2.02, 0.05), (x0 + 0.245, 1.06, -2.60 + sz), edge, name="armory_jamb")
    box((0.06, 0.10, 2.20), (x0 + 0.245, 2.045, -2.60), edge, name="armory_header")
    box((0.06, 0.12, 2.20), (x0 + 0.245, 0.06, -2.60), edge, name="armory_kick")
    box((0.012, 0.05, 0.56), (x0 + 0.282, 2.045, -2.60),
        mat("armory_plate", (0.32, 0.36, 0.30), metal=0.4, rough=0.45), name="armory_id_plate")

    # 中层枪架：两把卡宾枪上下分行平挂，枪口朝 +Z（远离门口），带枪托/弹匣/瞄具/握把剪影
    gx, cz = x0 - 0.02, -2.60
    for cy in (1.585, 1.90):
        box((0.060, 0.085, 0.50), (gx, cy + 0.012, cz + 0.08), gun, name="carbine_receiver")
        box((0.058, 0.050, 0.32), (gx, cy + 0.045, cz + 0.50), gun, name="carbine_handguard")
        box((0.072, 0.072, 0.018), (gx, cy + 0.045, cz + 0.663), gun, name="carbine_cap")
        cyl(0.017, 0.34, (gx, cy + 0.042, cz + 0.80), gun, rot=(HALF, 0.0, 0.0), verts=10,
            name="carbine_barrel")
        cyl(0.027, 0.075, (gx, cy + 0.042, cz + 0.955), gun, rot=(HALF, 0.0, 0.0), verts=10,
            name="carbine_muzzle")
        box((0.056, 0.082, 0.30), (gx, cy - 0.012, cz - 0.34), gun_poly, name="carbine_stock")
        box((0.050, 0.035, 0.16), (gx, cy + 0.055, cz - 0.30), gun_poly, name="carbine_cheek")
        box((0.066, 0.125, 0.04), (gx, cy - 0.005, cz - 0.505), gun, name="carbine_buttpad")
        box((0.052, 0.105, 0.055), (gx, cy - 0.085, cz - 0.16), gun_poly,
            rot=(-0.32, 0.0, 0.0), name="carbine_grip")
        box((0.034, 0.014, 0.16), (gx, cy - 0.060, cz - 0.055), gun, name="trigger_guard")
        box((0.05, 0.13, 0.075), (gx, cy - 0.105, cz + 0.075), gun_poly,
            rot=(-0.20, 0.0, 0.0), name="carbine_mag")
        box((0.04, 0.07, 0.045), (gx, cy - 0.012, cz + 0.43), gun_poly, name="carbine_foregrip")
        cyl(0.026, 0.26, (gx, cy + 0.098, cz + 0.03), gun, rot=(HALF, 0.0, 0.0), verts=12,
            name="carbine_scope")
        for zz in (cz - 0.05, cz + 0.10):
            box((0.045, 0.05, 0.03), (gx, cy + 0.078, zz), edge, name="scope_ring")

    # 下层弹药物资：三只弹药箱 + 一排竖放的备用弹匣
    can = mat("ammo_can", (0.20, 0.23, 0.14), metal=0.5, rough=0.55)
    lid = mat("ammo_lid", (0.16, 0.19, 0.11), metal=0.5, rough=0.5)
    for zz in (-3.25, -2.86, -2.47):
        box((0.30, 0.19, 0.28), (x0 - 0.06, 0.96, zz), can, bevel=0.01, name="ammo_can")
        box((0.31, 0.03, 0.29), (x0 - 0.06, 1.07, zz), lid, name="ammo_can_lid")
        box((0.03, 0.06, 0.14), (x0 - 0.218, 1.045, zz), gun, name="ammo_latch")
        box((0.016, 0.04, 0.18), (x0 - 0.222, 1.13, zz), gun, name="ammo_handle")
    for i in range(4):
        box((0.048, 0.17, 0.085), (x0 - 0.18 + i * 0.07, 0.955, -1.95), gun_poly,
            name="spare_mag")
    # 柜顶绿灯条（照明）+ 内嵌标签条
    box((0.04, 0.035, 1.70), (x0 + 0.22, 2.04, -2.60), em, name="armory_led")
    # 柜前地面：一条磨旧的黄线，和门口黄线连起来
    box((0.06, 0.004, 2.4), (x0 + 0.45, 0.028, -2.60),
        mat("paint_yellow", (0.62, 0.47, 0.10), rough=0.85), name="armory_line")


def build_medical():
    """右墙医疗柜：碰撞盒 0.55 × 2.1 × 1.6，中心 (5.7, 1.05, -2.6)。"""
    body = mat("med_body", (0.55, 0.56, 0.54), metal=0.35, rough=0.55)
    edge = mat("med_edge", (0.72, 0.73, 0.71), metal=0.3, rough=0.5)
    red = mat("med_red", (0.48, 0.09, 0.08), rough=0.6)
    white = mat("med_white", (0.82, 0.83, 0.80), rough=0.6)
    glass = mat("med_glass", (0.30, 0.38, 0.40), metal=0.1, rough=0.15)
    x0 = 5.70
    box((0.06, 2.10, 1.60), (x0 + 0.25, 1.05, -2.60), body, name="med_back")
    for dy in (2.07, 0.03):
        box((0.50, 0.06, 1.60), (x0, dy, -2.60), edge, name="med_top")
    for sz in (-0.80, 0.80):
        box((0.50, 2.10, 0.06), (x0, 1.05, -2.60 + sz), edge, name="med_side")
    box((0.48, 0.05, 1.50), (x0, 1.22, -2.60), body, name="med_shelf")
    box((0.48, 0.05, 1.50), (x0, 0.74, -2.60), body, name="med_shelf")
    # 药盒与器械盘
    for i, z in enumerate((-3.18, -2.92, -2.30)):
        box((0.16, 0.20, 0.34), (x0 - 0.12, 1.36, z), red if i == 0 else white,
            bevel=0.008, name="med_box")
    box((0.20, 0.10, 0.60), (x0 - 0.12, 1.04, -2.72),
        mat("med_tray", (0.30, 0.32, 0.33), metal=0.8, rough=0.35), name="med_tray")
    for i in range(4):
        cyl(0.026, 0.16, (x0 - 0.12, 1.12, -2.92 + i * 0.13), white, name="vial")
    # 上层输液袋（半透明蓝）+ 急救箱
    bag = mat("med_iv", (0.55, 0.68, 0.72), rough=0.3)
    for i, z in enumerate((-3.20, -3.08)):
        box((0.12, 0.28, 0.16), (x0 - 0.14, 1.62, z), bag, bevel=0.02, name="iv_bag")
    box((0.26, 0.20, 0.34), (x0 - 0.10, 1.62, -2.10), white, bevel=0.01, name="first_aid")
    # 下层再塞几摞敷料与药盒，别让柜子看起来是空的
    for i, z in enumerate((-3.10, -2.82, -2.50, -2.22)):
        box((0.20, 0.12, 0.26), (x0 - 0.12, 0.83, z),
            white if i % 2 == 0 else mat("med_khaki", (0.42, 0.40, 0.32), rough=0.8),
            bevel=0.006, name="med_stack")
        box((0.18, 0.03, 0.22), (x0 - 0.12, 0.90, z), white, name="med_lid")
    box((0.16, 0.14, 0.12), (x0 - 0.12, 0.86, -3.34),
        mat("med_bottle", (0.55, 0.62, 0.66), rough=0.3), bevel=0.01, name="med_bottle")
    box((0.10, 0.03, 0.10), (x0 - 0.225, 1.62, -2.10), red, name="cross_v")
    box((0.03, 0.10, 0.10), (x0 - 0.225, 1.62, -2.10), red, name="cross_h")
    # 柜顶白灯条
    em = mat("med_led", (0.85, 0.92, 1.0), rough=0.4, emit=(0.85, 0.92, 1.0), strength=4.5)
    box((0.04, 0.035, 1.20), (x0 - 0.22, 2.04, -2.60), em, name="med_led")
    # 前框包边 + 层板挡边（防止药瓶滑落，也把货架分层说清楚）
    for sz in (-0.785, 0.785):
        box((0.06, 2.02, 0.05), (x0 - 0.245, 1.06, -2.60 + sz), edge, name="med_jamb")
    box((0.06, 0.10, 1.60), (x0 - 0.245, 2.045, -2.60), edge, name="med_header")
    box((0.06, 0.12, 1.60), (x0 - 0.245, 0.06, -2.60), edge, name="med_kick")
    for ly in (1.26, 0.78):
        box((0.02, 0.035, 1.50), (x0 - 0.24, ly, -2.60), edge, name="med_shelf_lip")
    for ry in (1.46, 1.94):
        box((0.025, 0.05, 1.50), (x0 + 0.205, ry, -2.60), edge, name="med_rail")
    # 上层补两摞耗材盒，中层加两个药瓶，下层加绷带卷
    for i, yy in enumerate((1.31, 1.42)):
        box((0.18, 0.10, 0.26), (x0 - 0.12, yy, -2.68), white, bevel=0.006,
            name="med_supply_box")
    for i, zz in enumerate((-2.02, -1.90)):
        cyl(0.035, 0.14, (x0 - 0.12, 1.335, zz), white, verts=12, name="med_bottle_s")
        cyl(0.022, 0.03, (x0 - 0.12, 1.415, zz), red, verts=10, name="med_bottle_cap")
    for i, (yy, zz) in enumerate(((0.803, -1.98), (0.803, -1.86), (0.875, -1.92))):
        cyl(0.036, 0.20, (x0 - 0.12, yy, zz), white, rot=(0.0, HALF, 0.0), verts=10,
            name="bandage_roll")


def build_coffee_station():
    """右侧生活柜：咖啡机、水壶、杯子、冰箱，给房间一点生活痕迹。"""
    wood = mat("coffee_wood", (0.22, 0.16, 0.11), rough=0.6)
    body = mat("coffee_body", (0.16, 0.15, 0.13), rough=0.65)
    steel = mat("coffee_steel", (0.42, 0.43, 0.45), metal=0.9, rough=0.35)
    black = mat("coffee_black", (0.05, 0.05, 0.055), rough=0.5)
    white = mat("coffee_white", (0.72, 0.72, 0.68), rough=0.45)
    x0, z0 = 4.35, -4.15
    box((1.10, 1.20, 0.60), (x0, 0.60, z0), body, bevel=0.006, name="coffee_body")
    box((1.16, 0.05, 0.66), (x0, 1.22, z0), wood, bevel=0.008, name="coffee_top")
    for i in range(2):
        box((0.50, 0.90, 0.02), (x0 - 0.26 + i * 0.52, 0.62, z0 + 0.305), body,
            name="coffee_door")
        box((0.03, 0.22, 0.03), (x0 - 0.26 + i * 0.52, 0.62, z0 + 0.33), steel,
            name="coffee_handle")
    # 台面：咖啡机 + 水壶 + 三只杯子
    box((0.28, 0.38, 0.30), (x0 - 0.30, 1.43, z0), black, bevel=0.01, name="coffee_machine")
    box((0.22, 0.16, 0.10), (x0 - 0.30, 1.30, z0 + 0.18), steel, name="coffee_group")
    gls = mat("glass_clear", (0.32, 0.37, 0.36), rough=0.18)
    cyl(0.055, 0.10, (x0 - 0.30, 1.30, z0 + 0.22), gls, verts=16, name="coffee_cup")
    cyl(0.10, 0.22, (x0 + 0.10, 1.35, z0 - 0.12), steel, verts=20, name="kettle")
    torus(0.06, 0.010, (x0 + 0.22, 1.37, z0 - 0.12), steel, rot=(0.0, HALF, 0.0),
          name="kettle_handle")
    for i, z in enumerate((-0.08, 0.08, 0.24)):
        cyl(0.042, 0.09, (x0 + 0.36, 1.30, z0 + z), white, verts=16, name="cup")
    # 冰箱（柜子下半层做成不锈钢门）+ 横向拉手
    box((0.52, 0.55, 0.02), (x0 + 0.22, 0.42, z0 + 0.31), steel, name="fridge_door")
    box((0.40, 0.025, 0.03), (x0 + 0.22, 0.64, z0 + 0.33), steel, name="fridge_handle")
    # 柜体侧面深色包边 + 台面前沿木条，正面不再是一整块平板
    coffee_side = mat("coffee_side", (0.10, 0.10, 0.09), rough=0.7)
    for sx in (-0.56, 0.56):
        box((0.03, 1.18, 0.62), (x0 + sx, 0.60, z0), coffee_side, name="coffee_side")
    box((1.16, 0.04, 0.03), (x0, 1.20, z0 + 0.32), wood, name="counter_lip")
    # 墙上吊柜 + 柜下挂的两只马克杯
    box((0.90, 0.34, 0.30), (x0, 1.95, -4.35), wood, bevel=0.006, name="wall_cabinet")
    for i in range(2):
        box((0.42, 0.30, 0.02), (x0 - 0.22 + i * 0.44, 1.95, -4.19),
            mat("cabinet_door", (0.25, 0.19, 0.13), rough=0.55), name="cabinet_door")
    for i, mx in enumerate((-0.18, 0.18)):
        cyl(0.042, 0.09, (x0 + mx, 1.70, -4.30), white, verts=16, name="hanging_mug")
        torus(0.028, 0.008, (x0 + mx + 0.052, 1.70, -4.30), white,
              rot=(HALF, 0.0, 0.0), name="mug_handle")


# ---------------------------------------------------------------- 货架与杂物

def build_rack():
    """左后侧货架：0.9 宽 × 0.45 深 × 1.8 高，中心 (-3.6, 0.9, -1.2)。"""
    frame = mat("rack_frame", (0.16, 0.17, 0.17), metal=0.75, rough=0.45)
    deck = mat("rack_deck", (0.20, 0.19, 0.17), rough=0.85)
    x0, z0 = -3.60, -1.20
    for sx in (-0.43, 0.43):
        for sz in (-0.21, 0.21):
            box((0.05, 1.80, 0.05), (x0 + sx, 0.90, z0 + sz), frame, name="rack_post")
    for i in range(4):
        y = 0.22 + i * 0.48
        box((0.90, 0.03, 0.45), (x0, y, z0), deck, name="rack_deck")
        box((0.90, 0.05, 0.03), (x0, y + 0.04, z0 - 0.21), frame, name="rack_lip")
    # 层板上的箱子与工具
    cardboard = mat("cardboard", (0.42, 0.32, 0.21), rough=0.92)
    box((0.34, 0.26, 0.32), (x0 - 0.22, 0.37, z0), cardboard, name="carton")
    box((0.30, 0.10, 0.30), (x0 - 0.22, 0.54, z0),
        mat("tape", (0.55, 0.50, 0.36), rough=0.8), name="carton_tape")
    box((0.28, 0.20, 0.30), (x0 + 0.22, 0.34, z0), cardboard, rot=(0.0, 0.15, 0.0),
        name="carton2")
    box((0.32, 0.18, 0.26), (x0 - 0.18, 0.80, z0),
        mat("toolbox", (0.42, 0.13, 0.09), metal=0.4, rough=0.55), bevel=0.01,
        name="toolbox")
    box((0.14, 0.03, 0.03), (x0 - 0.18, 0.90, z0),
        mat("toolbox_handle", (0.10, 0.10, 0.10), rough=0.5), name="toolbox_handle")
    # 头盔与叠起的防弹背心
    helmet = mat("helmet", (0.24, 0.26, 0.18), rough=0.7)
    sphere(0.14, (x0 + 0.20, 0.98, z0), helmet, scale=(1.0, 0.72, 0.95), name="helmet")
    box((0.30, 0.14, 0.34), (x0 + 0.20, 1.32, z0),
        mat("vest", (0.20, 0.21, 0.16), rough=0.9), bevel=0.02, name="vest")
    # 油桶（红色，靠墙）
    cyl(0.16, 0.42, (x0 + 0.44, 1.06, z0),
        mat("oil_drum", (0.40, 0.13, 0.10), metal=0.5, rough=0.55), verts=20,
        name="oil_drum")
    for y in (1.20, 1.06, 0.92):
        torus(0.165, 0.012, (x0 + 0.44, y, z0),
              mat("drum_rib", (0.30, 0.10, 0.08), metal=0.6, rough=0.5), name="drum_rib")


def build_workbench():
    """后墙左侧检修台：2.0 宽 × 0.70 深 × 0.92 高，中心 (-1.60, 0.46, 4.14)。"""
    steel = mat("bench_steel", (0.17, 0.18, 0.19), metal=0.8, rough=0.42)
    top = mat("bench_top", (0.26, 0.27, 0.26), metal=0.6, rough=0.55)
    peg = mat("bench_peg", (0.24, 0.25, 0.24), metal=0.55, rough=0.6)
    x0, z0 = -1.60, 4.14
    box((2.00, 0.06, 0.70), (x0, 0.89, z0), top, bevel=0.008, name="bench_top")
    for sx in (-0.94, 0.94):
        for sz in (-0.28, 0.28):
            box((0.06, 0.86, 0.06), (x0 + sx, 0.43, z0 + sz), steel, name="bench_leg")
    box((1.94, 0.04, 0.60), (x0, 0.20, z0), steel, name="bench_shelf")
    box((1.94, 0.10, 0.05), (x0, 0.10, z0 + 0.28), steel, name="bench_rail")
    # 墙面洞洞板 + 挂件剪影
    box((1.90, 0.86, 0.03), (x0, 1.58, 4.46), peg, name="bench_pegboard")
    tool = mat("bench_tool", (0.10, 0.10, 0.11), metal=0.85, rough=0.35)
    for i in range(7):
        box((0.05, 0.26 + (i % 3) * 0.06, 0.03), (x0 - 0.72 + i * 0.24, 1.56, 4.44),
            tool, name="bench_tool")
    for i in range(3):
        box((0.16, 0.10, 0.10), (x0 - 0.68 + i * 0.30, 1.24, 4.44), tool,
            name="bench_bin")
    # 台面上的台钳、零件盘、工具箱
    box((0.20, 0.16, 0.14), (x0 - 0.72, 0.99, z0 - 0.10),
        mat("bench_vice", (0.20, 0.38, 0.36), metal=0.7, rough=0.4), name="bench_vice")
    box((0.06, 0.10, 0.06), (x0 - 0.72, 1.10, z0 - 0.10), steel, name="vice_jaw")
    box((0.26, 0.06, 0.20), (x0 - 0.18, 0.95, z0 + 0.06),
        mat("bench_tray", (0.30, 0.31, 0.32), metal=0.7, rough=0.4), name="bench_tray")
    for i in range(4):
        cyl(0.012, 0.05, (x0 - 0.26 + i * 0.05, 0.99, z0 + 0.06),
            mat("brass", (0.52, 0.40, 0.16), metal=0.9, rough=0.25), verts=10,
            name="bench_screw")
    box((0.34, 0.18, 0.22), (x0 + 0.46, 0.99, z0), 
        mat("bench_case", (0.34, 0.16, 0.10), metal=0.35, rough=0.55), bevel=0.01,
        name="bench_case")
    # 台下电缆盘与气瓶
    cyl(0.24, 0.18, (x0 + 0.60, 0.32, z0 + 0.10),
        mat("cable_spool", (0.20, 0.18, 0.14), rough=0.85), rot=(0.0, 0.0, HALF),
        verts=18, name="cable_spool")
    cyl(0.11, 0.62, (x0 - 0.66, 0.33, z0 + 0.16),
        mat("gas_bottle", (0.18, 0.30, 0.24), metal=0.7, rough=0.4), verts=16,
        name="gas_bottle")
    torus(0.30, 0.014, (x0 + 0.10, 0.08, z0 - 0.02),
          mat("bench_cable", (0.09, 0.09, 0.09), rough=0.9), rot=(HALF, 0.0, 0.0),
          name="bench_cable")


def build_walls_decor():
    """后墙 (z=+4.5) 一扇钢制卷帘门 / 前墙的工具板、地图、白板与挂钟。"""
    steel = mat("door_steel", (0.14, 0.15, 0.16), metal=0.85, rough=0.4)
    steel2 = mat("door_steel2", (0.20, 0.21, 0.22), metal=0.8, rough=0.45)
    em_green = mat("exit_green", (0.35, 1.0, 0.45), rough=0.4, emit=(0.35, 1.0, 0.45),
                   strength=5.0)

    # 后墙卷帘门：门洞 1.7×2.3，门框 + 帘片 + 侧轨 + 电机
    dx, dz = 3.20, 4.47
    for x in (dx - 0.92, dx + 0.92):
        box((0.10, 2.45, 0.18), (x, 1.22, dz - 0.02), steel2, name="door_jamb")
    box((2.00, 0.14, 0.20), (dx, 2.50, dz - 0.02), steel2, name="door_head")
    for i in range(10):
        box((1.78, 0.20, 0.05), (dx, 0.28 + i * 0.21, dz - 0.04), steel,
            name="shutter_slat")
    cyl(0.09, 1.70, (dx, 2.42, dz - 0.10), steel2, rot=(0.0, HALF, 0.0), name="shutter_roll")
    box((0.26, 0.20, 0.24), (dx + 1.02, 2.30, dz - 0.06), steel2, name="door_motor")
    # EXIT 绿灯 + 键盘锁
    box((0.34, 0.16, 0.04), (dx - 1.18, 2.05, dz - 0.10), em_green, name="exit_sign")
    box((0.14, 0.20, 0.04), (dx - 1.14, 1.22, dz - 0.10), steel2, name="door_panel")
    for i in range(6):
        box((0.035, 0.022, 0.012), (dx - 1.18 + (i % 3) * 0.045,
                                     1.27 - (i // 3) * 0.045, dz - 0.13),
            mat("keypad_key", (0.55, 0.55, 0.52), rough=0.6), name="keypad_key")

    # 前墙左侧挂板：方孔板 + 三把工具
    px, pz = -3.20, -4.47
    box((1.30, 0.95, 0.03), (px, 1.62, pz), mat("pegboard", (0.30, 0.30, 0.28), rough=0.8),
        name="pegboard")
    tool_steel = mat("tool_steel", (0.35, 0.36, 0.38), metal=1.0, rough=0.3)
    for i, (ox, oy) in enumerate(((-0.40, 0.10), (-0.10, -0.05), (0.24, 0.12))):
        box((0.05, 0.34, 0.03), (px + ox, 1.62 + oy, pz + 0.03), tool_steel, name="wrench")
        box((0.14, 0.06, 0.03), (px + ox, 1.80 + oy, pz + 0.03), tool_steel, name="wrench_head")
    # 战术地图（贴在前墙右侧）
    map_mat = mat("map_paper", (0.62, 0.60, 0.50), rough=0.85)
    box((1.70, 1.12, 0.02), (2.10, 1.76, pz), map_mat, name="tactical_map")
    ink = mat("map_ink", (0.20, 0.22, 0.24), rough=0.7)
    for i in range(4):
        box((1.56, 0.012, 0.005), (2.10, 1.40 + i * 0.22, pz + 0.015), ink, name="map_line")
    for i in range(3):
        box((0.012, 0.96, 0.005), (1.70 + i * 0.40, 1.76, pz + 0.015), ink, name="map_line")
    for i, (mx, mz) in enumerate(((1.96, 0.20), (2.26, -0.14), (2.10, 0.34))):
        cyl(0.02, 0.006, (mx, 1.76 + mz, pz + 0.02),
            mat("map_mark", (0.55, 0.12, 0.10), rough=0.6), rot=(HALF, 0.0, 0.0),
            name="map_mark")
    # 白板 + 马克笔槽
    box((1.10, 0.80, 0.02), (0.20, 1.80, pz), mat("whiteboard", (0.60, 0.61, 0.58),
        rough=0.18), name="whiteboard")
    # 白板上的作战草图：几条折线与三个标记点
    board_ink = mat("board_ink", (0.16, 0.20, 0.26), rough=0.6)
    for i in range(3):
        box((0.62, 0.014, 0.006), (0.18, 1.92 - i * 0.18, pz + 0.015), board_ink,
            rot=(0.0, 0.0, 0.06 - i * 0.05), name="board_line")
    for i in range(2):
        box((0.014, 0.34, 0.006), (-0.08 + i * 0.46, 1.80, pz + 0.015), board_ink,
            name="board_line")
    for i, (mx, my) in enumerate(((-0.30, 1.60), (0.12, 1.72), (0.52, 1.58))):
        cyl(0.03, 0.006, (mx, my, pz + 0.02),
            mat("board_mark", (0.60, 0.12, 0.10), rough=0.6), rot=(HALF, 0.0, 0.0),
            name="board_mark")
    box((1.14, 0.04, 0.06), (0.20, 1.38, pz + 0.02),
        mat("whiteboard_tray", (0.28, 0.29, 0.30), metal=0.5, rough=0.5),
        name="whiteboard_tray")
    # 挂钟（右墙）
    cyl(0.16, 0.035, (5.96, 2.10, 1.40),
        mat("clock_face", (0.80, 0.80, 0.76), rough=0.5), rot=(0.0, 0.0, HALF),
        name="clock_face")
    cyl(0.17, 0.02, (5.98, 2.10, 1.40),
        mat("clock_rim", (0.10, 0.10, 0.11), metal=0.6, rough=0.4), rot=(0.0, 0.0, HALF),
        name="clock_rim")
    for ang, ln in ((0.0, 0.11), (HALF, 0.075)):
        box((0.12, 0.012, 0.006), (5.94, 2.10, 1.40), ink,
            rot=(0.0, 0.0, ang), name="clock_hand")
    # 灭火器（门边）
    cyl(0.075, 0.42, (4.40, 0.24, 4.16),
        mat("extinguisher", (0.52, 0.10, 0.09), metal=0.4, rough=0.5), verts=16,
        name="extinguisher")
    cyl(0.035, 0.08, (4.40, 0.49, 4.16),
        mat("ext_hose", (0.05, 0.05, 0.05), rough=0.7), name="ext_nozzle")
    box((0.14, 0.03, 0.10), (4.40, 0.36, 4.10),
        mat("ext_bracket", (0.20, 0.20, 0.21), metal=0.7, rough=0.4), name="ext_bracket")


def build_wall_extra():
    """右墙的两幅挂图、终端上方的 RAVEN 铭牌、门边的急救箱、咖啡角的菜单板。"""
    frame = mat("poster_frame", (0.10, 0.10, 0.11), metal=0.4, rough=0.5)
    poster_a = mat("poster_a", (0.30, 0.33, 0.28), rough=0.85)
    poster_b = mat("poster_b", (0.42, 0.33, 0.20), rough=0.85)
    ink = mat("poster_ink", (0.85, 0.86, 0.82), rough=0.7)
    for i, (z, face) in enumerate(((0.70, poster_a), (2.30, poster_b))):
        box((0.03, 0.98, 0.70), (5.985, 1.72, z), frame, name="poster_frame")
        box((0.02, 0.88, 0.60), (5.972, 1.72, z), face, name="poster")
        # 海报上的几道排线，远看像印刷内容
        for j in range(4):
            box((0.01, 0.035, 0.44 - j * 0.06), (5.960, 1.94 - j * 0.12, z),
                ink, name="poster_line")
        box((0.012, 0.10, 0.10), (5.958, 1.34, z + 0.16), ink, name="poster_mark")
    # 终端上方：RAVEN 铭牌
    plate = mat("raven_plate", (0.055, 0.06, 0.065), metal=0.6, rough=0.35)
    box((0.96, 0.26, 0.03), (0.0, 2.52, -4.47), plate, name="raven_plate")
    cy = mat("raven_led", (0.30, 0.80, 1.0), rough=0.4, emit=(0.30, 0.80, 1.0), strength=4.0)
    for i in range(5):
        box((0.035, 0.10 + i * 0.012, 0.01), (-0.36 + i * 0.10, 2.52, -4.45),
            cy, name="raven_stripe")
    # 门边急救箱
    red = mat("firstaid_red", (0.52, 0.10, 0.09), rough=0.55)
    white = mat("firstaid_white", (0.82, 0.83, 0.80), rough=0.6)
    box((0.06, 0.40, 0.34), (2.30, 1.50, 4.46), red, bevel=0.01, name="firstaid")
    box((0.02, 0.16, 0.05), (2.265, 1.50, 4.46), white, name="firstaid_cross_v")
    box((0.02, 0.05, 0.16), (2.265, 1.50, 4.46), white, name="firstaid_cross_h")
    # 咖啡角菜单板（挂在吊柜下方）
    slate = mat("menu_slate", (0.12, 0.12, 0.11), rough=0.85)
    chalk = mat("menu_chalk", (0.75, 0.76, 0.72), rough=0.8)
    box((0.62, 0.44, 0.02), (3.35, 1.72, -4.44), slate, name="menu_board")
    for i in range(4):
        box((0.42 - (i % 2) * 0.10, 0.02, 0.008), (3.27, 1.79 - i * 0.09, -4.42),
            chalk, name="menu_line")
    # 左墙挂钩：挂着的防弹背心与头盔
    hook = mat("hook", (0.18, 0.18, 0.19), metal=0.8, rough=0.4)
    for z in (3.00, 3.52):
        box((0.12, 0.05, 0.05), (-5.92, 2.06, z), hook, name="hook")
    box((0.22, 0.52, 0.42), (-5.89, 1.74, 3.26),
        mat("hanging_vest", (0.19, 0.21, 0.16), rough=0.92), bevel=0.03,
        name="hanging_vest")
    sphere(0.14, (-5.88, 2.08, 3.56),
           mat("hanging_helmet", (0.17, 0.19, 0.15), rough=0.75),
           scale=(1.0, 0.7, 1.0), name="hanging_helmet")


def build_clutter():
    """地毯、垃圾桶、木箱堆、沙袋墙、行军包、散落弹壳与纸。"""
    rug = mat("rug", (0.085, 0.088, 0.082), rough=0.98)
    rug2 = mat("rug_edge", (0.15, 0.135, 0.10), rough=0.97)
    box((3.60, 0.012, 2.60), (0.0, 0.034, 0.30), rug, name="rug")
    for sx in (-1.72, 1.72):
        box((0.08, 0.014, 2.60), (sx, 0.035, 0.30), rug2, name="rug_border")
    for sz in (-1.22, 1.22):
        box((3.60, 0.014, 0.08), (0.0, 0.035, 0.30 + sz), rug2, name="rug_border")

    # 垃圾桶（锥形桶身 + 黑色垃圾袋）
    cyl(0.17, 0.42, (4.20, 0.21, 2.80),
        mat("bin", (0.18, 0.19, 0.19), metal=0.6, rough=0.5), verts=18, name="bin")
    cyl(0.185, 0.03, (4.20, 0.43, 2.80),
        mat("bin_rim", (0.12, 0.13, 0.13), metal=0.7, rough=0.45), verts=18, name="bin_rim")
    sphere(0.16, (4.20, 0.44, 2.80),
           mat("bag_black", (0.05, 0.05, 0.055), rough=0.8), scale=(1.0, 0.45, 1.0),
           name="bin_bag")
    # 木箱堆（左下角）
    crate = mat("crate_wood", (0.34, 0.24, 0.14), rough=0.88)
    crate_edge = mat("crate_edge", (0.30, 0.21, 0.12), rough=0.86)
    for i, (cx, cz, cy, yaw) in enumerate(((-4.40, 3.20, 0.16, 0.10),
                                           (-3.60, 3.26, 0.16, -0.22),
                                           (-4.05, 2.55, 0.16, 0.35))):
        box((0.62, 0.32, 0.62), (cx, cy, cz), crate, rot=(0.0, yaw, 0.0), name="crate")
        for sx in (-0.28, 0.28):
            for sz in (-0.28, 0.28):
                box((0.07, 0.33, 0.07), (cx + sx, cy, cz + sz), crate_edge,
                    rot=(0.0, yaw, 0.0), name="crate_post")
        box((0.26, 0.12, 0.012), (cx, cy + 0.02, cz + 0.315),
            mat("crate_stencil", (0.50, 0.42, 0.28), rough=0.85), rot=(0.0, yaw, 0.0),
            name="crate_stencil")
    box((0.56, 0.30, 0.56), (-4.02, 0.48, 2.98), crate, rot=(0.0, 0.25, 0.0), name="crate")
    # 沙袋墙（右侧，靠咖啡柜下方）
    sand = mat("sandbag", (0.34, 0.31, 0.22), rough=0.95)
    for row in range(3):
        for i in range(3 - row % 2):
            sx = 4.70 + i * 0.30 + (row % 2) * 0.15
            sphere(0.16, (sx, 0.10 + row * 0.14, 3.95), sand, scale=(1.5, 0.75, 1.0),
                   name="sandbag")
    # 行军包与头盔
    olive = mat("duffel", (0.17, 0.18, 0.13), rough=0.95)
    box((0.72, 0.32, 0.32), (-1.70, 0.16, 3.55), olive, rot=(0.0, 0.18, 0.0),
        bevel=0.05, name="duffel")
    for sx in (-0.22, 0.06, 0.26):
        box((0.05, 0.34, 0.34), (-1.70 + sx, 0.16, 3.55),
            mat("duffel_strap", (0.10, 0.11, 0.08), rough=0.9),
            rot=(0.0, 0.18, 0.0), name="duffel_strap")
    box((0.10, 0.06, 0.22), (-1.70, 0.34, 3.55),
        mat("duffel_handle", (0.09, 0.10, 0.07), rough=0.9), name="duffel_handle")
    sphere(0.13, (1.90, 0.11, 3.20), mat("helmet2", (0.17, 0.18, 0.14), rough=0.8),
           scale=(1.0, 0.62, 1.0), name="helmet_floor")
    # 散落纸张与弹壳
    paper = mat("paper", (0.52, 0.51, 0.46), rough=0.92)
    for i, (px, pz, yaw) in enumerate(((-1.10, 1.60, 0.4), (1.30, 2.10, -0.7),
                                       (-2.20, 0.60, 1.1))):
        box((0.21, 0.004, 0.29), (px, 0.026, pz), paper, rot=(0.0, 0.0, yaw),
            name="floor_paper")
    brass = mat("brass", (0.55, 0.44, 0.16), metal=1.0, rough=0.3)
    for i in range(14):
        bx = -1.9 + (i * 0.37) % 4.2
        bz = 2.6 - (i * 0.61) % 2.4
        cyl(0.009, 0.05, (bx, 0.028, bz), brass, rot=(HALF, 0.0, i * 0.7), name="shell")


def build_services():
    """机电层：风管法兰、红色喷淋主管、回风口、明装线管，让房间看起来真的在用。"""
    galv = mat("steel_galv", (0.39, 0.41, 0.43), metal=0.9, rough=0.35)
    steel = mat("steel_dark", (0.085, 0.09, 0.10), metal=0.85, rough=0.4)
    red = mat("extinguisher", (0.52, 0.10, 0.09), metal=0.4, rough=0.5)
    dark = mat("grille", (0.14, 0.15, 0.16), metal=0.6, rough=0.5)

    # 主风管上的法兰盘（现成风管位于 y=2.86, z=-3.6）
    for fx in (-3.1, -0.2, 2.7):
        cyl(0.142, 0.06, (fx, 2.86, -3.6), galv, rot=(0.0, HALF, 0.0), verts=16,
            name="duct_flange")

    # 喷淋主管（红）：吊杆、下垂短管、喷头
    cyl(0.034, 11.60, (0.0, 3.02, -0.55), red, rot=(0.0, HALF, 0.0), verts=12,
        name="sprinkler_main")
    for hx in (-4.5, -1.5, 1.5, 4.5):
        box((0.028, 0.16, 0.028), (hx, 3.11, -0.55), galv, name="sprinkler_hanger")
    for hx in (-3.3, -1.1, 1.1, 3.3):
        cyl(0.016, 0.10, (hx, 2.955, -0.55), red, verts=8, name="sprinkler_drop")
        cyl(0.048, 0.008, (hx, 2.900, -0.55), galv, verts=12, name="sprinkler_head")

    # 两个天花回风口
    for gx in (-4.6, 4.6):
        box((0.74, 0.038, 0.54), (gx, 3.172, 0.05), galv, name="ceiling_grille_frame")
        box((0.66, 0.014, 0.46), (gx, 3.150, 0.05), dark, name="ceiling_grille_dark")
        for gi in range(5):
            box((0.65, 0.014, 0.032), (gx, 3.136, 0.05 - 0.17 + gi * 0.085), galv,
                name="ceiling_grille_slat")

    # 后墙：电源箱向上并入桥架，再横走到左端上吊顶
    tube([(-0.2, 2.10, 4.43), (-0.2, 2.35, 4.43), (-0.2, 2.62, 4.43), (-0.2, 2.98, 4.43)],
         0.018, galv, name="conduit_back_riser")
    tube([(-0.2, 2.98, 4.44), (-2.4, 2.98, 4.44), (-4.6, 2.98, 4.44), (-4.6, 3.16, 4.44)],
         0.018, galv, name="conduit_back_run")
    box((0.16, 0.18, 0.06), (-4.6, 2.98, 4.45), steel, name="conduit_junction")
    # 左右墙：柜顶明装线管上顶
    tube([(-5.972, 2.10, -1.55), (-5.972, 2.50, -1.55), (-5.972, 2.88, -1.55),
          (-5.972, 3.16, -1.55)], 0.018, galv, name="conduit_left")
    box((0.055, 0.20, 0.16), (-5.955, 2.72, -1.55), steel, name="conduit_box_left")
    tube([(5.972, 2.10, -3.20), (5.972, 2.45, -3.20), (5.972, 2.85, -3.20),
          (5.972, 3.16, -3.20)], 0.018, galv, name="conduit_right")
    # 前墙：RAVEN 铭牌两侧引上，右侧再横走
    tube([(-0.50, 2.68, -4.455), (-0.50, 2.85, -4.455), (-0.50, 3.02, -4.455),
          (-0.50, 3.16, -4.455)], 0.015, galv, name="conduit_raven_l")
    tube([(0.54, 2.68, -4.455), (0.54, 2.88, -4.455), (0.54, 3.02, -4.455),
          (2.2, 3.02, -4.455), (4.75, 3.02, -4.455)], 0.015, galv, name="conduit_raven_r")
    box((0.14, 0.14, 0.06), (4.75, 3.02, -4.455), steel, name="conduit_junction_f")


def build_signage():
    """功能标牌：终端/军火/医疗/工坊/咖啡/出口/仓储的实体字与背板。"""
    white = mat("poster_ink", (0.85, 0.86, 0.82), rough=0.7)
    ink = mat("board_ink", (0.16, 0.20, 0.26), rough=0.6)
    amber = mat("paint_yellow", (0.62, 0.47, 0.10), rough=0.85)
    steel = mat("steel_dark", (0.085, 0.09, 0.10), metal=0.85, rough=0.4)
    red = mat("firstaid_red", (0.52, 0.10, 0.09), rough=0.55)
    chalk = mat("menu_chalk", (0.75, 0.76, 0.72), rough=0.8)

    # 终端铭牌 RAVEN（右侧留字，左侧保留原来的五道青色灯条）
    text3d("RAVEN", 0.115, (0.22, 2.52, -4.449), "front", white, name="label_raven")

    # 左墙 ARMORY 灯箱牌
    box((0.035, 0.28, 1.12), (-5.984, 2.39, -2.60), steel, name="armory_sign_plate")
    text3d("ARMORY", 0.145, (-5.962, 2.40, -2.60), "left", white, name="label_armory")
    box((0.036, 0.018, 1.04), (-5.958, 2.272, -2.60), amber, name="armory_sign_stripe")

    # 右墙 MEDBAY 白底红十字牌
    box((0.035, 0.36, 1.06), (5.984, 2.40, -2.60), white, name="medbay_sign_plate")
    box((0.036, 0.18, 0.06), (5.962, 2.40, -2.92), red, name="medbay_cross_h")
    box((0.036, 0.06, 0.18), (5.962, 2.40, -2.92), red, name="medbay_cross_v")
    text3d("MEDBAY", 0.125, (5.960, 2.40, -2.47), "right", ink, name="label_medbay")

    # 后墙工作台上方 WORKSHOP 02
    box((1.46, 0.24, 0.03), (-1.60, 2.30, 4.487), steel, name="workshop_sign_plate")
    text3d("WORKSHOP 02", 0.145, (-1.60, 2.31, 4.468), "back", white, name="label_workshop")
    box((1.32, 0.016, 0.012), (-1.60, 2.205, 4.472), amber, name="workshop_sign_stripe")

    # 左墙大字编号与副标
    text3d("B-04", 0.36, (-5.962, 2.24, 1.95), "left", amber, extrude=0.003,
           name="label_b04")
    text3d("FORWARD BASE", 0.072, (-5.965, 1.89, 1.95), "left", white, name="label_b04_sub")

    # 菜单板标题与几行短粉笔字（原来的横线已下移）
    text3d("COFFEE", 0.075, (3.35, 1.875, -4.423), "front", chalk, name="label_coffee")
    for i, tw in enumerate((0.20, 0.26, 0.16)):
        box((tw, 0.02, 0.006), (3.35 - 0.17 + tw * 0.5, 1.70 - i * 0.09, -4.417), chalk,
            name="menu_chalk_text")

    # EXIT 灯牌上的深色字
    text3d("EXIT", 0.078, (2.02, 2.05, 4.343), "back", ink, extrude=0.003, name="label_exit")

    # 灭火器上方 FIRE 牌
    box((0.42, 0.16, 0.025), (4.40, 0.95, 4.487), red, name="fire_sign_plate")
    text3d("FIRE", 0.082, (4.40, 0.95, 4.470), "back", white, name="label_fire")

    # 后墙左侧仓储区 STORES 喷字
    text3d("STORES", 0.20, (-5.05, 2.25, 4.484), "back", amber, name="label_stores")


def main():
    reset()
    build_shell()
    build_desk()
    build_chair()
    build_armory()
    build_medical()
    build_coffee_station()
    build_rack()
    build_workbench()
    build_walls_decor()
    build_wall_extra()
    build_clutter()
    build_services()
    build_signage()
    export("base_room")


def join_by_material():
    """把同材质的网格合成一个对象：GLB 里几百个 MeshInstance 会拖垮 draw call。"""
    groups = {}
    for o in list(bpy.data.objects):
        if o.type != "MESH":
            continue
        key = o.data.materials[0].name if o.data.materials else "none"
        groups.setdefault(key, []).append(o)
    for key, objs in groups.items():
        if len(objs) < 2:
            continue
        bpy.ops.object.select_all(action="DESELECT")
        for o in objs:
            o.select_set(True)
        bpy.context.view_layer.objects.active = objs[0]
        bpy.ops.object.join()
        bpy.context.active_object.name = "M_" + key


def export(name):
    join_by_material()
    path = os.path.join(OUT, name + ".glb")
    bpy.ops.export_scene.gltf(filepath=path, export_format="GLB", export_apply=True)
    print("BLENDER: %-12s %6.1f KB" % (name, os.path.getsize(path) / 1024.0))


if __name__ == "__main__":
    main()
