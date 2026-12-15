r"""废弃工厂外观构件套件：用 Blender 生成 12 个 GLB 外观模块。

用法：
    "D:\software\Blender 5.3\blender.exe" --background --python tools/blender/gen_factory_kit.py
输出：assets/maps/models/factory/*.glb（每件一个文件，文件名见 KIT，代码按名字 load）

约定（与 gen_base_room.py / gen_props.py 一致）：
- 脚本里全部用 Godot 口径 (x, y, z)，+Y 朝上，由 g2b() 换成 Blender 的 Z-up。
- 构件正面朝 +Z；原点 = 安装基准点：贴墙构件原点在墙面（z = 0），形体向 +Z 外凸；
  整体建筑（门卫室、角楼）原点在占地中心、地面（y = 0）。
- 材质只用平色 Principled BSDF（base_color + metallic + roughness），不贴图：项目没有 UV 图集。
- 每件单独 reset -> 建模 -> join_by_material() -> 导出，GLB 里同材质只剩一个网格（draw call 可控）。

各件的局部尺寸与原点（Godot 坐标，单位米）：
  hall_wall_panel   5.0 x 7.0 x 0.36    原点：墙板底边中点、墙面；x 居中，y 0..7，z 0..0.36（壁柱外凸）
  hall_window       3.0 x 1.6 x 0.30    原点：洞口底边中点、墙面；窗框 z 0..0.14，窗台外凸 0.30
  hall_roller_door  4.0 x 2.6（洞口）   原点：地面、洞口中心；卷轴箱在洞口之上（y 2.6..3.05）
  hall_roof_unit    5.0 x 3.0 x 1.06    原点：屋檐线（z=0）底边中点；两个锯齿，脊高 1.06
  hall_pipe_rack    5.0 长              原点：墙面、最低一根管的轴心；三根管在 y 0 / 0.30 / 0.60
                                         挂到墙上 y = 5.6 处，三根管即 5.6 / 5.9 / 6.2，最外点外凸 0.15
  office_wall_panel 5.0 x 3.4 x 0.32    原点：墙板底边中点、墙面
  office_window     1.8 x 1.5 x 0.30    原点：洞口底边中点、墙面；窗台外凸 0.30
  office_door       1.8 x 2.4 x 0.26    原点：地面、洞口中心
  dock_canopy       5.0 x 4.15 x 1.40   原点：墙面、斜撑落点（y=0）；顶板外缘在 z = 4.15
  guard_booth       10.0 x 7.5 x 3.36   原点：占地中心、地面
  corner_tower      5.0 x 5.0 x 9.25    原点：占地中心、地面
  factory_sign      6.0 x 1.2 x 0.30    原点：面板底边中点、墙面；面板离墙 0.10

单件三角面预算 < 3000，导出后脚本会打印三角面数。
"""
import bpy
import bmesh
import math
import os

ROOT = os.path.abspath(os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", ".."))
OUT = os.path.join(ROOT, "assets", "maps", "models", "factory")

PI = math.pi
HALF = PI * 0.5
MATS = {}


# ---------------------------------------------------------------- 基础工具

def g2b(v):
    return (v[0], -v[2], v[1])


def g2b_size(s):
    return (s[0], s[2], s[1])


def mat(name, color, metal=0.0, rough=0.8, emit=None, strength=0.0):
    if name in MATS:
        return MATS[name]
    m = bpy.data.materials.new(name)
    m.use_nodes = True
    b = m.node_tree.nodes.get("Principled BSDF")
    b.inputs["Base Color"].default_value = (color[0], color[1], color[2], 1.0)
    b.inputs["Metallic"].default_value = metal
    b.inputs["Roughness"].default_value = rough
    if emit is not None:
        b.inputs["Emission Color"].default_value = (emit[0], emit[1], emit[2], 1.0)
        b.inputs["Emission Strength"].default_value = strength
    MATS[name] = m
    return m


def box(size, loc, material, bevel=0.0, name=""):
    bpy.ops.mesh.primitive_cube_add(size=1.0, location=g2b(loc))
    o = bpy.context.active_object
    o.name = name or "box"
    o.scale = g2b_size(size)
    bpy.ops.object.transform_apply(location=False, rotation=False, scale=True)
    if bevel > 0.0:
        mod = o.modifiers.new("Bevel", "BEVEL")
        mod.width = bevel
        mod.segments = 1
        bpy.ops.object.modifier_apply(modifier=mod.name)
    o.data.materials.append(material)
    return o


def cyl(radius, depth, loc, material, rot=(0.0, 0.0, 0.0), verts=14, name=""):
    bpy.ops.mesh.primitive_cylinder_add(vertices=verts, radius=radius, depth=depth,
                                        location=g2b(loc), rotation=rot)
    o = bpy.context.active_object
    o.name = name or "cyl"
    o.data.materials.append(material)
    return o


def poly3d(loop, vec, material, name="plate"):
    """把共面多边形 loop（Godot 3D 点）沿 vec 挤出成实体。用于斜板、破玻璃、型材。"""
    n = len(loop)
    if n < 3:
        return None
    pts = [g2b(p) for p in loop]
    off = g2b(vec)
    verts = pts + [(p[0] + off[0], p[1] + off[1], p[2] + off[2]) for p in pts]
    faces = [tuple(range(n)), tuple(range(2 * n - 1, n - 1, -1))]
    for i in range(n):
        j = (i + 1) % n
        faces.append((i, j, n + j, n + i))
    me = bpy.data.meshes.new(name)
    me.from_pydata(verts, [], faces)
    me.validate()
    bm = bmesh.new()
    bm.from_mesh(me)
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    bm.to_mesh(me)
    bm.free()
    o = bpy.data.objects.new(name, me)
    bpy.context.scene.collection.objects.link(o)
    me.materials.append(material)
    return o


def beam(p0, p1, w, h, material, name="beam"):
    """从 p0 到 p1 的矩形截面构件；w 为侧向宽度，h 为竖向/面内厚度。桁架、斜撑、爬梯都用它。"""
    d = [p1[i] - p0[i] for i in range(3)]
    ln = math.sqrt(d[0] ** 2 + d[1] ** 2 + d[2] ** 2)
    if ln < 1e-6:
        return None
    d = [c / ln for c in d]
    up = (0.0, 1.0, 0.0)
    if abs(d[1]) > 0.985:
        up = (0.0, 0.0, 1.0)
    s = [d[1] * up[2] - d[2] * up[1], d[2] * up[0] - d[0] * up[2], d[0] * up[1] - d[1] * up[0]]
    sl = math.sqrt(s[0] ** 2 + s[1] ** 2 + s[2] ** 2)
    s = [c / sl for c in s]
    t = [s[1] * d[2] - s[2] * d[1], s[2] * d[0] - s[0] * d[2], s[0] * d[1] - s[1] * d[0]]
    loop = []
    for su, tu in ((-1, -1), (1, -1), (1, 1), (-1, 1)):
        loop.append((p0[0] + s[0] * su * w * 0.5 + t[0] * tu * h * 0.5,
                     p0[1] + s[1] * su * w * 0.5 + t[1] * tu * h * 0.5,
                     p0[2] + s[2] * su * w * 0.5 + t[2] * tu * h * 0.5))
    return poly3d(loop, (p1[0] - p0[0], p1[1] - p0[1], p1[2] - p0[2]), material, name)


def wall_cells(axis, at, thick, a0, a1, h0, h1, holes, material, name="wall"):
    """带洞口的墙：axis='x' 墙沿 X 走（a=x，at=z），axis='z' 墙沿 Z 走（a=z，at=x）。
    holes 为 (a0, a1, y0, y1)。按洞口边界切格子，落在洞口里的格子跳过。"""
    axs = sorted(set([a0, a1] + [h[0] for h in holes] + [h[1] for h in holes]))
    ays = sorted(set([h0, h1] + [h[2] for h in holes] + [h[3] for h in holes]))
    for i in range(len(axs) - 1):
        for j in range(len(ays) - 1):
            x0, x1 = axs[i], axs[i + 1]
            y0, y1 = ays[j], ays[j + 1]
            if x1 - x0 < 1e-4 or y1 - y0 < 1e-4:
                continue
            cx, cy = (x0 + x1) * 0.5, (y0 + y1) * 0.5
            skip = False
            for (hx0, hx1, hy0, hy1) in holes:
                if hx0 - 1e-4 <= cx <= hx1 + 1e-4 and hy0 - 1e-4 <= cy <= hy1 + 1e-4:
                    skip = True
                    break
            if skip:
                continue
            if axis == "x":
                box((x1 - x0, y1 - y0, thick), (cx, cy, at), material, name=name)
            else:
                box((thick, y1 - y0, x1 - x0), (at, cy, cx), material, name=name)


def plate(pts, thick, material, name="plate"):
    """任意朝向的薄板：按 Newell 法线方向挤出 thick（玻璃、破片都用它）。"""
    nx = ny = nz = 0.0
    n = len(pts)
    for i in range(n):
        a = pts[i]
        b = pts[(i + 1) % n]
        nx += (a[1] - b[1]) * (a[2] + b[2])
        ny += (a[2] - b[2]) * (a[0] + b[0])
        nz += (a[0] - b[0]) * (a[1] + b[1])
    ln = math.sqrt(nx * nx + ny * ny + nz * nz)
    if ln < 1e-9:
        return None
    return poly3d(pts, (nx / ln * thick, ny / ln * thick, nz / ln * thick), material, name)


def glass_quad(pts, thick, material, name="glass"):
    return plate(pts, thick, material, name)


def stain(pts, z, material, name="stain"):
    """贴在 z 面上的薄锈迹/污渍片。"""
    return poly3d([(p[0], p[1], z) for p in pts], (0.0, 0.0, 0.004), material, name)


def streak(x, y, w, h, z, material, lean=0.0, name="streak"):
    """自上而下的水锈痕：上宽下窄，像从钉孔、窗台或檐口淌下来的一小束。"""
    return poly3d([(x - w * 0.5, y, z), (x + w * 0.5, y, z),
                   (x + w * 0.18 + lean, y - h, z), (x - w * 0.06 + lean, y - h, z)],
                  (0.0, 0.0, 0.004), material, name)


def reset():
    bpy.ops.wm.read_factory_settings(use_empty=True)
    MATS.clear()


def join_by_material():
    """同材质合并：GLB 里几百个 MeshInstance 会拖垮 draw call。"""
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


def count_tris():
    total = 0
    for o in bpy.data.objects:
        if o.type != "MESH":
            continue
        me = o.data
        me.calc_loop_triangles()
        total += len(me.loop_triangles)
    return total


def export(name):
    join_by_material()
    tris = count_tris()
    path = os.path.join(OUT, name + ".glb")
    bpy.ops.export_scene.gltf(filepath=path, export_format="GLB", export_apply=True)
    kb = os.path.getsize(path) / 1024.0
    print("BLENDER: %s %.1f KB" % (name, kb))
    print("TRIS: %s %d" % (name, tris))
    return name, kb, tris


# ---------------------------------------------------------------- 1 主厂房墙板

def build_hall_wall_panel():
    conc = mat("f_concrete", (0.336, 0.330, 0.312), rough=0.95)
    conc_d = mat("f_concrete_dark", (0.246, 0.243, 0.232), rough=0.96)
    sheet = mat("f_sheet", (0.298, 0.322, 0.330), metal=0.55, rough=0.56)
    sheet_d = mat("f_sheet_dark", (0.222, 0.243, 0.252), metal=0.5, rough=0.62)
    steel = mat("f_steel", (0.105, 0.110, 0.115), metal=0.85, rough=0.45)
    rust = mat("f_rust", (0.190, 0.125, 0.085), rough=0.90)

    # 贴墙底板
    box((5.0, 7.0, 0.05), (0.0, 3.5, 0.025), sheet_d, name="panel_back")

    # 竖向压型墙板：0.40 间距、11 道梯形折（比卷帘门瓦楞宽一倍，不再像卷帘）
    N_RIB = 11
    for i in range(N_RIB):
        x = -2.0 + 0.40 * i
        loop = [(x - 0.20, 0.52, 0.04), (x + 0.20, 0.52, 0.04),
                (x + 0.095, 0.52, 0.150), (x - 0.095, 0.52, 0.150)]
        poly3d(loop, (0.0, 6.32, 0.0), sheet, name="corrugation")

    # 横向墙梁盖缝 + 自攻钉（断开大面积同纹理）
    box((4.68, 0.07, 0.03), (0.0, 3.50, 0.158), sheet_d, name="girt_cover")
    for i in range(N_RIB):
        box((0.035, 0.035, 0.018), (-2.0 + 0.40 * i, 3.50, 0.178), steel, name="girt_screw")
    for i in range(0, N_RIB, 2):
        for yb in (0.70, 2.40, 4.50, 6.55):
            box((0.032, 0.032, 0.016), (-2.0 + 0.40 * i, yb, 0.158), steel, name="screw")

    # 两端壁柱（外凸 0.06，即 z 到 0.36）
    for sx in (-1.0, 1.0):
        x = 2.42 * sx
        box((0.16, 6.50, 0.36), (x, 3.75, 0.18), sheet_d, name="pilaster")
        box((0.20, 0.08, 0.34), (x, 6.90, 0.170), steel, name="pilaster_cap")
        for yb in (0.95, 2.45, 3.95, 5.45, 6.70):
            box((0.06, 0.06, 0.03), (x, yb, 0.345), steel, name="bolt")
    # 壁柱上的细锈水痕
    for sx in (-1.0, 1.0):
        for (yb, hh, ww) in ((6.65, 0.52, 0.085), (3.90, 0.30, 0.06), (0.90, 0.34, 0.07)):
            streak(2.42 * sx, yb, ww, hh, 0.356, rust, name="bolt_rust")

    # 混凝土裙 + 勒脚
    box((5.0, 0.50, 0.34), (0.0, 0.25, 0.17), conc, name="skirt")
    box((5.0, 0.08, 0.345), (0.0, 0.04, 0.1725), conc_d, name="skirt_base")
    box((5.0, 0.05, 0.36), (0.0, 0.505, 0.18), conc_d, name="skirt_band")
    for (sx, w, h) in ((-1.48, 0.26, 0.36), (-0.28, 0.14, 0.22), (0.82, 0.20, 0.30),
                       (1.86, 0.22, 0.38), (2.14, 0.09, 0.18)):
        streak(sx, 0.32 + h, w, h, 0.341, rust, name="skirt_rust")

    # 顶部压顶 + 滴水（收在 z=0.36 以内）
    box((5.02, 0.14, 0.30), (0.0, 6.93, 0.15), sheet_d, name="coping")
    box((5.02, 0.04, 0.03), (0.0, 6.84, 0.345), steel, name="coping_drip")
    box((5.02, 0.03, 0.02), (0.0, 6.845, 0.31), conc_d, name="coping_shadow")

    # 上部自垂百叶通风口
    vx, vy = 1.32, 5.95
    box((0.72, 0.48, 0.035), (vx, vy, 0.168), sheet_d, name="vent_frame")
    box((0.60, 0.36, 0.012), (vx, vy, 0.190), steel, name="vent_dark")
    for k in range(4):
        box((0.58, 0.032, 0.030), (vx, vy - 0.115 + 0.078 * k, 0.207), sheet, name="vent_louver")

    # 检修电源箱 + 沿墙线管
    box((0.22, 0.30, 0.075), (-2.17, 1.62, 0.185), sheet_d, name="jbox")
    box((0.15, 0.03, 0.008), (-2.17, 1.70, 0.225), steel, name="jbox_latch")
    cyl(0.018, 1.12, (-2.17, 0.93, 0.172), steel, verts=8, name="conduit")
    for yb in (0.62, 1.16):
        box((0.07, 0.035, 0.05), (-2.17, yb, 0.168), steel, name="conduit_clip")

    # 墙板编号牌（贴在壁柱旁）
    box((0.34, 0.16, 0.02), (-1.60, 1.28, 0.170), conc_d, name="tag")
    box((0.26, 0.03, 0.01), (-1.60, 1.32, 0.184), steel, name="tag_line")
    box((0.16, 0.03, 0.01), (-1.60, 1.24, 0.184), steel, name="tag_line")


# ---------------------------------------------------------------- 2 厂房高窗

def build_hall_window():
    steel = mat("w_steel", (0.300, 0.315, 0.320), metal=0.7, rough=0.50)
    steel_d = mat("w_steel_dark", (0.130, 0.135, 0.140), metal=0.8, rough=0.45)
    glass = mat("w_glass", (0.140, 0.185, 0.190), metal=0.35, rough=0.18)
    glass_b = mat("w_glass_broken", (0.420, 0.500, 0.500), metal=0.15, rough=0.12)
    sill = mat("w_sill", (0.290, 0.285, 0.270), rough=0.85)
    rust = mat("w_rust", (0.195, 0.135, 0.095), rough=0.90)

    D = 0.14
    # 外框
    box((3.00, 0.09, D), (0.0, 1.555, D * 0.5), steel, name="frame_top")
    box((3.00, 0.09, D), (0.0, 0.045, D * 0.5), steel, name="frame_bottom")
    box((0.09, 1.42, D), (-1.455, 0.800, D * 0.5), steel, name="frame_left")
    box((0.09, 1.42, D), (1.455, 0.800, D * 0.5), steel, name="frame_right")
    # 中挺 + 横档（4 格）
    box((0.07, 1.42, D), (0.0, 0.800, 0.070), steel, name="mullion")
    box((2.82, 0.07, D), (0.0, 0.800, 0.070), steel, name="transom")
    # 框内侧压条
    for zz in (0.028, 0.112):
        box((2.82, 0.02, 0.018), (0.0, 1.505, zz), steel_d, name="bead")
        box((2.82, 0.02, 0.018), (0.0, 0.095, zz), steel_d, name="bead")
    # 上排窗的细横档（把大玻璃再分格）+ 框角螺栓
    for sx in (-0.72, 0.72):
        box((1.34, 0.028, 0.060), (sx, 1.18, 0.070), steel_d, name="glazing_bar")
    for (bx, by) in ((-1.46, 0.06), (-1.46, 1.54), (1.46, 0.06), (1.46, 1.54),
                     (-0.05, 1.54), (0.05, 0.06)):
        box((0.035, 0.035, 0.012), (bx, by, 0.146), steel_d, name="frame_bolt")

    # 玻璃：左下那片缺角
    gz = 0.075
    glass_quad([(0.035, 0.835, gz), (1.410, 0.835, gz), (1.410, 1.510, gz), (0.035, 1.510, gz)],
               0.02, glass, "pane")
    glass_quad([(-1.410, 0.835, gz), (-0.035, 0.835, gz), (-0.035, 1.510, gz), (-1.410, 1.510, gz)],
               0.02, glass, "pane")
    glass_quad([(0.035, 0.090, gz), (1.410, 0.090, gz), (1.410, 0.765, gz), (0.035, 0.765, gz)],
               0.02, glass, "pane")
    # 破片：右上角炸开，剩一块挂在洞口上沿
    poly3d([(-1.410, 0.090, gz), (-0.035, 0.090, gz), (-0.035, 0.400, gz),
            (-0.430, 0.765, gz), (-1.410, 0.765, gz)], (0.0, 0.0, 0.02), glass_b, "pane_broken")
    poly3d([(-0.100, 0.780, 0.086), (-0.420, 0.740, 0.086), (-0.140, 0.610, 0.086)],
           (0.0, 0.0, 0.012), glass_b, "shard")
    poly3d([(-0.470, 0.775, 0.090), (-0.760, 0.700, 0.090), (-0.700, 0.600, 0.090)],
           (0.0, 0.0, 0.010), glass_b, "shard")
    # 裂纹
    for (a, b) in (((-0.035, 0.400), (-0.330, 0.560)), ((-0.035, 0.400), (-0.520, 0.330)),
                   ((-0.035, 0.400), (-0.180, 0.230))):
        beam((a[0], a[1], 0.084), (b[0], b[1], 0.084), 0.010, 0.002, steel_d, "crack")

    # 窗台：外凸 0.30，带坡度与滴水线
    box((3.24, 0.06, 0.30), (0.0, -0.005, 0.15), sill, name="sill")
    poly3d([(-1.62, 0.026, 0.30), (1.62, 0.026, 0.30), (1.62, 0.020, 0.02), (-1.62, 0.020, 0.02)],
           (0.0, -0.055, 0.0), sill, "sill_slope")
    box((3.24, 0.02, 0.02), (0.0, -0.052, 0.292), steel_d, name="sill_drip")
    for sx in (-1.30, 1.30):
        box((0.09, 0.14, 0.20), (sx, -0.080, 0.12), sill, name="sill_corbel")

    # 过梁、侧边泛水、预埋锚板
    box((3.30, 0.09, 0.16), (0.0, 1.655, 0.08), steel_d, name="lintel")
    box((3.30, 0.02, 0.20), (0.0, 1.600, 0.10), steel_d, name="drip_flash")
    for sx in (-1.52, 1.52):
        box((0.06, 1.70, 0.02), (sx, 0.80, 0.145), steel_d, name="side_flash")
    for (ax, ay) in ((-1.50, 1.60), (1.50, 1.60), (-1.50, 0.06), (1.50, 0.06)):
        box((0.10, 0.10, 0.02), (ax, ay, 0.15), steel_d, name="anchor")
    # 窗台正面的短锈水与过梁底的小锈痕
    for sx in (-1.05, 0.55):
        streak(sx, -0.004, 0.11, 0.056, 0.3015, rust, name="sill_rust")
    for sx in (-1.22, 0.88):
        streak(sx, 1.70, 0.11, 0.085, 0.1605, rust, name="lintel_rust")


# ---------------------------------------------------------------- 3 卷帘门

def build_hall_roller_door():
    steel = mat("d_steel", (0.230, 0.240, 0.245), metal=0.75, rough=0.50)
    steel_d = mat("d_steel_dark", (0.115, 0.120, 0.125), metal=0.85, rough=0.45)
    slat_a = mat("d_slat_a", (0.280, 0.292, 0.300), metal=0.6, rough=0.55)
    slat_b = mat("d_slat_b", (0.245, 0.256, 0.264), metal=0.6, rough=0.55)
    yellow = mat("d_yellow", (0.62, 0.46, 0.10), rough=0.75)
    rubber = mat("d_rubber", (0.055, 0.055, 0.058), rough=0.85)
    sign = mat("d_sign", (0.62, 0.60, 0.55), rough=0.8)

    # 导轨（两侧）
    for sx in (-1.0, 1.0):
        box((0.13, 2.98, 0.24), (1.935 * sx, 1.49, 0.12), steel, name="guide_rail")
        box((0.05, 2.98, 0.05), (1.878 * sx, 1.49, 0.055), steel_d, name="rail_channel")
        for yb in (0.25, 1.35, 2.45):
            box((0.16, 0.10, 0.28), (1.945 * sx, yb, 0.14), steel_d, name="rail_bracket")
        for yb in (0.55, 2.20):
            box((0.135, 0.12, 0.03), (1.935 * sx, yb, 0.242), yellow, name="rail_mark")

    # 卷轴箱 + 门楣
    box((4.30, 0.44, 0.40), (0.0, 2.78, 0.20), steel, name="head_box")
    box((4.36, 0.05, 0.46), (0.0, 3.02, 0.23), steel_d, name="head_lip")
    box((4.30, 0.04, 0.03), (0.0, 2.56, 0.39), steel_d, name="head_trim")
    cyl(0.17, 3.68, (0.0, 2.72, 0.21), steel_d, rot=(0.0, HALF, 0.0), verts=16, name="roller_drum")
    box((0.18, 0.20, 0.24), (-1.94, 2.72, 0.20), steel_d, name="drum_bearing")
    box((0.18, 0.20, 0.24), (1.94, 2.72, 0.20), steel_d, name="drum_bearing")

    # 帘片 12 道（交错 8mm，远看是弧形咬合）
    for i in range(12):
        yc = 0.14 + 0.1005 + 0.201 * i
        zc = 0.160 + (0.008 if i % 2 else 0.0)
        m = slat_b if i % 4 == 3 else slat_a
        box((3.70, 0.196, 0.05), (0.0, yc, zc), m, name="slat")
    # 底梁 + 橡胶密封 + 拉手
    box((3.74, 0.13, 0.10), (0.0, 0.075, 0.165), steel, name="bottom_bar")
    box((3.74, 0.03, 0.09), (0.0, 0.005, 0.160), rubber, name="seal")
    box((0.34, 0.045, 0.05), (0.0, 0.150, 0.235), steel_d, name="handle")
    for sx in (-0.13, 0.13):
        box((0.04, 0.03, 0.06), (sx, 0.150, 0.195), steel_d, name="handle_lug")
    # 底梁黄黑警示斜纹（远看先认出这是卷帘门）
    for i in range(9):
        hx = -1.60 + 0.40 * i
        beam((hx - 0.075, 0.132, 0.218), (hx + 0.075, 0.020, 0.218), 0.005, 0.075, yellow, "hazard_stripe")
    # 中心锁盒
    box((0.16, 0.20, 0.03), (0.0, 0.225, 0.246), steel_d, name="lock_box")
    cyl(0.035, 0.02, (0.0, 0.240, 0.266), steel, rot=(HALF, 0.0, 0.0), verts=10, name="lock_face")
    box((0.012, 0.035, 0.006), (0.0, 0.240, 0.278), rubber, name="lock_slot")

    # 门楣上的标牌与检修口
    box((0.78, 0.20, 0.03), (1.30, 2.78, 0.415), sign, name="plate")
    for i in range(3):
        box((0.56 - i * 0.10, 0.022, 0.006), (1.30, 2.84 - i * 0.05, 0.422), steel_d, name="plate_line")
    box((0.26, 0.26, 0.03), (-1.55, 2.78, 0.415), steel_d, name="hatch")
    for bx in (-1.15, -0.38, 0.38, 1.88):
        box((0.05, 0.05, 0.02), (bx, 2.925, 0.406), steel_d, name="head_bolt")
    # 卷轴箱下的挡水檐
    poly3d([(-2.15, 2.555, 0.02), (2.15, 2.555, 0.02), (2.15, 2.545, 0.085), (-2.15, 2.545, 0.085)],
           (0.0, 0.0, 0.005), steel_d, "hood")


# ---------------------------------------------------------------- 4 锯齿采光屋顶

def build_hall_roof_unit():
    sheet = mat("r_sheet", (0.255, 0.262, 0.262), metal=0.55, rough=0.60)
    sheet_d = mat("r_sheet_dark", (0.180, 0.188, 0.190), metal=0.55, rough=0.62)
    steel = mat("r_steel", (0.165, 0.170, 0.175), metal=0.80, rough=0.48)
    steel_d = mat("r_steel_dark", (0.120, 0.125, 0.128), metal=0.85, rough=0.45)
    glass = mat("r_glass", (0.200, 0.245, 0.245), metal=0.30, rough=0.30)
    glass_l = mat("r_glass_lit", (0.330, 0.380, 0.370), metal=0.25, rough=0.35)
    rust = mat("r_rust", (0.190, 0.130, 0.090), rough=0.90)

    Y_HI = 1.06
    Y_LO = 0.20
    GLASS_HI = Y_HI - 0.02
    GLASS_LO = 0.22
    BAY = 0.94
    for k, (zf, zb) in enumerate(((0.02, 1.50), (1.52, 3.00))):
        # 竖向采光面：按竖框分 5 格装玻璃；第 2 齿第 3 格真正缺一块（不再叠贴一片）
        for b in range(5):
            xa = -2.35 + BAY * b + 0.03
            xb = -2.35 + BAY * (b + 1) - 0.03
            if k == 1 and b == 2:
                poly3d([(xa, GLASS_LO, zf + 0.02), (xb, GLASS_LO, zf + 0.02),
                        (xb, GLASS_LO + 0.30, zf + 0.02), (xa + 0.36, GLASS_LO + 0.42, zf + 0.02),
                        (xa, GLASS_LO + 0.30, zf + 0.02)], (0.0, 0.0, 0.018), glass, "glazing_remnant")
                poly3d([(xb - 0.30, GLASS_LO + 0.30, zf + 0.035), (xb, GLASS_LO + 0.30, zf + 0.035),
                        (xb, GLASS_LO + 0.50, zf + 0.035)], (0.0, 0.0, 0.012), glass_l, "glazing_shard")
                poly3d([(xa + 0.36, GLASS_LO + 0.42, zf + 0.030), (xb - 0.30, GLASS_LO + 0.30, zf + 0.030),
                        (xa + 0.50, GLASS_LO + 0.86, zf + 0.020)], (0.0, 0.0, 0.012), glass_l, "glazing_shard")
            else:
                glass_quad([(xa, GLASS_LO, zf + 0.02), (xb, GLASS_LO, zf + 0.02),
                            (xb, GLASS_HI, zf + 0.02), (xa, GLASS_HI, zf + 0.02)], 0.024, glass, "glazing")
        # 竖框 6 根 + 中横档 + 上槛
        for i in range(6):
            x = -2.35 + BAY * i
            box((0.055, Y_HI - 0.26, 0.07), (x, (0.22 + GLASS_HI) * 0.5, zf + 0.01), steel, name="glazing_bar")
        box((4.76, 0.045, 0.07), (0.0, 0.86, zf + 0.015), steel, name="glazing_transom")
        box((4.76, 0.055, 0.10), (0.0, GLASS_HI + 0.01, zf + 0.015), steel_d, name="glazing_head")
        # 采光面下槛
        box((4.80, 0.10, 0.12), (0.0, 0.175, zf + 0.04), steel_d, name="glazing_curb")
        # 斜屋面
        poly3d([(-2.50, Y_HI, zf), (2.50, Y_HI, zf), (2.50, Y_LO, zb), (-2.50, Y_LO, zb)],
               (0.0, -0.05, 0.0), sheet, "roof_deck")
        # 屋面条肋（沿坡向）
        for i in range(6):
            x = -2.30 + 0.92 * i
            beam((x, Y_HI + 0.005, zf + 0.04), (x, Y_LO - 0.02, zb - 0.04), 0.06, 0.055, sheet_d, "roof_rib")
        # 檩条（横向，托在屋面板下）
        for t in (0.22, 0.52, 0.82):
            y = Y_HI - (Y_HI - Y_LO) * t - 0.075
            z = zf + (zb - zf) * t
            beam((-2.50, y, z), (2.50, y, z), 0.07, 0.11, steel, "purlin")
        # 屋脊工字钢
        box((5.00, 0.035, 0.16), (0.0, Y_HI, zf), steel, name="beam_flange_top")
        box((5.00, 0.17, 0.04), (0.0, Y_HI - 0.10, zf), steel, name="beam_web")
        box((5.00, 0.035, 0.16), (0.0, Y_HI - 0.19, zf), steel, name="beam_flange_bot")
        # 山墙端封边
        for sx in (-2.52, 2.52):
            beam((sx, Y_HI, zf + 0.02), (sx, Y_LO, zb - 0.02), 0.05, 0.22, sheet_d, "fascia")
        # 檐沟
        box((4.90, 0.03, 0.16), (0.0, Y_LO - 0.05, zb - 0.02), sheet_d, name="gutter_bot")
        box((4.90, 0.10, 0.03), (0.0, Y_LO + 0.01, zb - 0.10), sheet_d, name="gutter_in")
        box((4.90, 0.10, 0.03), (0.0, Y_LO + 0.01, zb + 0.06), sheet_d, name="gutter_out")
        # 下槛上沿的两条短锈水
        for (sx, ww, hh) in ((-1.72, 0.11, 0.085), (-0.62, 0.07, 0.070)):
            streak(sx, 0.224, ww, hh, zf + 0.101, rust, name="curb_rust")

    # 檐口泛水
    box((5.02, 0.08, 0.20), (0.0, Y_HI + 0.03, 0.09), steel_d, name="eave_flash")
    # 檐沟下的两个短落水嘴（贴住檐沟底）
    for sx in (-2.20, 2.20):
        cyl(0.042, 0.18, (sx, 0.075, 2.93), steel_d, verts=10, name="gutter_spout")
    # 两端支座
    for sx in (-1.0, 1.0):
        box((0.16, 0.16, 3.0), (2.34 * sx, 0.12, 1.52), steel, name="seat")


# ---------------------------------------------------------------- 5 墙身管线束

def build_hall_pipe_rack():
    p_a = mat("p_pipe_a", (0.320, 0.300, 0.270), metal=0.55, rough=0.62)
    p_b = mat("p_pipe_b", (0.400, 0.420, 0.430), metal=1.0, rough=0.40)
    p_c = mat("p_pipe_c", (0.300, 0.190, 0.110), metal=0.40, rough=0.82)
    clamp = mat("p_clamp", (0.120, 0.125, 0.130), metal=0.80, rough=0.45)
    steel = mat("p_steel", (0.180, 0.185, 0.190), metal=0.75, rough=0.50)
    rust = mat("p_rust", (0.290, 0.155, 0.085), rough=0.90)

    PIPES = ((0.110, 0.000, 0.260, p_a), (0.070, 0.300, 0.225, p_b), (0.045, 0.600, 0.195, p_c))
    for (rad, y, z, m) in PIPES:
        cyl(rad, 5.00, (0.0, y, z), m, rot=(0.0, HALF, 0.0), verts=16, name="pipe")
        # 端面法兰
        for sx in (-1.0, 1.0):
            cyl(rad + 0.030, 0.035, (2.480 * sx, y, z), steel, rot=(0.0, HALF, 0.0), verts=16, name="pipe_end")

    # 支架：竖向托板 + 短臂，每 1.3 米一组
    for x in (-2.00, -0.70, 0.70, 2.00):
        box((0.07, 0.92, 0.05), (x, 0.30, 0.030), steel, name="bracket_bar")
        box((0.07, 0.05, 0.24), (x, 0.000, 0.145), steel, name="bracket_arm")
        box((0.07, 0.05, 0.20), (x, 0.300, 0.125), steel, name="bracket_arm")
        box((0.07, 0.05, 0.17), (x, 0.600, 0.110), steel, name="bracket_arm")
        for (rad, y, z, m) in PIPES:
            cyl(rad + 0.012, 0.055, (x, y, z), clamp, rot=(0.0, HALF, 0.0), verts=12, name="pipe_clamp")
        # 支架横担上的固定螺栓
        for by in (-0.08, 0.30, 0.68):
            box((0.032, 0.032, 0.022), (x, by, 0.064), clamp, name="bar_bolt")

    # 中间法兰（带螺栓）
    for (rad, y, z, m) in PIPES[:2]:
        for sx in (-1.0, 1.0):
            xf = 1.30 * sx
            cyl(rad + 0.055, 0.045, (xf, y, z), steel, rot=(0.0, HALF, 0.0), verts=16, name="flange")
            for k in range(4):
                ang = HALF * k + 0.4
                box((0.03, 0.03, 0.06),
                    (xf, y + math.cos(ang) * (rad + 0.035), z + math.sin(ang) * (rad + 0.035)),
                    clamp, name="flange_bolt")

    # 小管上的阀门
    cyl(0.075, 0.09, (0.45, 0.600, 0.195), steel, rot=(0.0, HALF, 0.0), verts=10, name="valve_body")
    cyl(0.010, 0.10, (0.45, 0.660, 0.195), steel, rot=(0.0, 0.0, 0.0), verts=8, name="valve_stem")
    cyl(0.085, 0.02, (0.45, 0.715, 0.195), rust, rot=(0.0, 0.0, 0.0), verts=12, name="valve_wheel")
    for k in range(3):
        ang = PI * 2.0 * k / 3.0
        beam((0.45, 0.705, 0.195), (0.45 + math.cos(ang) * 0.080, 0.705, 0.195 + math.sin(ang) * 0.080),
             0.012, 0.012, rust, "valve_spoke")

    # 管身锈蚀段：贴身的锈色套箍（不再有悬在管前的锈色贴片）
    for (sx, w, idx) in ((-1.86, 0.46, 0), (-0.10, 0.22, 0), (1.72, 0.34, 0),
                         (0.92, 0.20, 1), (-0.15, 0.16, 2)):
        rad, y, z, m = PIPES[idx]
        cyl(rad + 0.003, w, (sx, y, z), rust, rot=(0.0, HALF, 0.0), verts=16, name="rust_sleeve")
    # 大管上的旧黄漆识别环
    band_m = mat("p_band", (0.46, 0.37, 0.16), rough=0.78)
    cyl(0.110 + 0.0025, 0.06, (0.32, 0.0, 0.26), band_m, rot=(0.0, HALF, 0.0), verts=16, name="id_band")


# ---------------------------------------------------------------- 6 办公楼墙板

def build_office_wall_panel():
    plaster = mat("o_plaster", (0.470, 0.458, 0.428), rough=0.92)
    plaster_d = mat("o_plaster_dark", (0.395, 0.383, 0.356), rough=0.93)
    groove = mat("o_groove", (0.235, 0.230, 0.222), rough=0.95)
    trim = mat("o_trim", (0.360, 0.352, 0.335), rough=0.88)
    steel = mat("o_steel", (0.150, 0.155, 0.158), metal=0.7, rough=0.50)
    rust = mat("o_rust", (0.205, 0.150, 0.108), rough=0.90)

    # 四块抹灰面，横竖各一道凹缝
    for (x0, x1, y0, y1) in ((-2.50, -0.02, 1.07, 3.40), (0.02, 2.50, 1.07, 3.40),
                             (-2.50, -0.02, 0.25, 1.03), (0.02, 2.50, 0.25, 1.03)):
        box((x1 - x0, y1 - y0, 0.25), ((x0 + x1) * 0.5, (y0 + y1) * 0.5, 0.125),
            plaster, bevel=0.006, name="panel")
    # 凹缝底板
    box((0.04, 3.15, 0.18), (0.0, 1.825, 0.09), groove, name="groove_v")
    box((5.00, 0.04, 0.18), (0.0, 1.05, 0.09), groove, name="groove_h")

    # 窗下墙（低处那块略深，压一道线脚）
    box((4.60, 0.74, 0.02), (0.0, 0.64, 0.255), plaster_d, name="spandrel")
    box((5.00, 0.07, 0.30), (0.0, 1.115, 0.15), trim, name="sill_band")
    box((5.00, 0.02, 0.02), (0.0, 1.065, 0.295), groove, name="sill_shadow")

    # 压顶 + 滴水
    box((5.04, 0.12, 0.32), (0.0, 3.34, 0.16), trim, name="coping")
    box((5.04, 0.03, 0.03), (0.0, 3.265, 0.305), groove, name="coping_drip")
    box((5.04, 0.03, 0.02), (0.0, 3.270, 0.245), groove, name="coping_shadow")

    # 勒脚
    box((5.02, 0.25, 0.28), (0.0, 0.125, 0.14), plaster_d, name="plinth")
    box((5.02, 0.03, 0.29), (0.0, 0.255, 0.145), groove, name="plinth_line")

    # 两端壁柱线 + 分格竖线
    for sx in (-1.0, 1.0):
        box((0.12, 3.15, 0.03), (2.44 * sx, 1.825, 0.265), trim, name="quoin")
        box((0.05, 3.15, 0.01), (2.492 * sx, 1.825, 0.275), groove, name="quoin_line")

    # 落水痕：上宽下窄的渐细锈水（不再是从压顶垂下的整块梯形）
    for (sx, w, h) in ((-2.16, 0.16, 0.95), (-0.68, 0.09, 0.52), (1.36, 0.13, 0.68), (2.02, 0.07, 0.36)):
        streak(sx, 3.26, w, h, 0.252, rust, name="rain_streak")
    # 修补块
    box((0.30, 0.22, 0.012), (-1.30, 2.20, 0.256), plaster_d, name="patch")
    box((0.26, 0.05, 0.010), (-1.30, 2.10, 0.262), steel, name="patch_line")

    # 右端雨水立管 + 集水斗（墙面原本整片空白）
    px = 2.18
    cyl(0.042, 2.74, (px, 1.72, 0.268), steel, verts=12, name="downpipe")
    box((0.22, 0.17, 0.16), (px, 3.08, 0.235), trim, name="pipe_hopper")
    box((0.16, 0.10, 0.05), (px, 3.02, 0.305), steel, name="hopper_mouth")
    for yb in (0.62, 1.62, 2.66):
        box((0.14, 0.045, 0.095), (px, yb, 0.248), steel, name="pipe_clip")
    box((0.16, 0.07, 0.05), (px, 0.335, 0.268), steel, name="pipe_grate")
    streak(px - 0.02, 3.22, 0.10, 0.80, 0.252, rust, name="pipe_rust")

    # 通风百叶
    vx, vy = -1.32, 2.92
    box((0.62, 0.38, 0.03), (vx, vy, 0.258), trim, name="louver_frame")
    box((0.50, 0.27, 0.012), (vx, vy, 0.276), groove, name="louver_dark")
    for k in range(4):
        box((0.50, 0.030, 0.016), (vx, vy - 0.092 + 0.061 * k, 0.286), trim, name="louver_slat")

    # 左侧小接线箱与沿墙线管
    box((0.17, 0.24, 0.06), (-2.16, 1.92, 0.275), plaster_d, name="jbox")
    box((0.11, 0.025, 0.008), (-2.16, 1.99, 0.308), steel, name="jbox_lid")
    cyl(0.016, 0.92, (-2.16, 1.33, 0.282), steel, verts=8, name="conduit")
    for yb in (1.24, 1.60):
        box((0.06, 0.03, 0.045), (-2.16, yb, 0.284), steel, name="conduit_clip")


# ---------------------------------------------------------------- 7 办公楼窗

def build_office_window():
    alu = mat("ow_alu", (0.520, 0.535, 0.545), metal=1.0, rough=0.38)
    alu_d = mat("ow_alu_dark", (0.330, 0.340, 0.348), metal=0.9, rough=0.42)
    glass = mat("ow_glass", (0.150, 0.190, 0.195), metal=0.35, rough=0.15)
    sill = mat("ow_sill", (0.480, 0.470, 0.450), rough=0.85)
    rubber = mat("ow_rubber", (0.060, 0.060, 0.062), rough=0.88)

    D = 0.12
    # 外框
    box((1.80, 0.07, D), (0.0, 1.465, D * 0.5), alu, name="frame_top")
    box((1.80, 0.07, D), (0.0, 0.035, D * 0.5), alu, name="frame_bottom")
    box((0.07, 1.36, D), (-0.865, 0.750, D * 0.5), alu, name="frame_left")
    box((0.07, 1.36, D), (0.865, 0.750, D * 0.5), alu, name="frame_right")
    # 横档（上部为可开启扇，下部固定）
    box((1.66, 0.055, D), (0.0, 0.950, D * 0.5), alu, name="transom")
    box((0.055, 1.36, D), (0.0, 0.750, D * 0.5), alu, name="mullion")
    # 玻璃 4 格
    gz = 0.062
    for (x0, x1, y0, y1) in ((-0.80, -0.03, 0.09, 0.92), (0.03, 0.80, 0.09, 0.92),
                             (-0.80, -0.03, 0.98, 1.42), (0.03, 0.80, 0.98, 1.42)):
        glass_quad([(x0, y0, gz), (x1, y0, gz), (x1, y1, gz), (x0, y1, gz)], 0.018, glass, "pane")
    # 上扇的开启扇边框（内侧凸线，读得出是推拉/上悬扇）
    for sx in (-1.0, 1.0):
        x0, x1 = (-0.80, -0.035) if sx < 0 else (0.035, 0.80)
        xc, ww = (x0 + x1) * 0.5, x1 - x0
        box((ww, 0.036, 0.030), (xc, 1.402, 0.067), alu_d, name="sash_top")
        box((ww, 0.036, 0.030), (xc, 0.988, 0.067), alu_d, name="sash_bottom")
        box((0.030, 0.44, 0.030), (x0 + 0.015, 1.195, 0.067), alu_d, name="sash_side")
        box((0.030, 0.44, 0.030), (x1 - 0.015, 1.195, 0.067), alu_d, name="sash_side")
    # 开启扇的胶条与压线
    box((1.70, 0.016, 0.02), (0.0, 1.428, 0.055), rubber, name="gasket")
    box((1.70, 0.016, 0.02), (0.0, 1.428, 0.078), alu_d, name="bead")
    box((0.016, 1.34, 0.02), (-0.828, 0.750, 0.078), alu_d, name="bead")
    box((0.016, 1.34, 0.02), (0.828, 0.750, 0.078), alu_d, name="bead")
    # 窗台：外凸 0.30，带坡度、滴水槽和牛腿
    box((1.98, 0.07, 0.30), (0.0, -0.035, 0.15), sill, name="sill")
    poly3d([(-0.99, 0.000, 0.30), (0.99, 0.000, 0.30), (0.99, -0.006, 0.02), (-0.99, -0.006, 0.02)],
           (0.0, -0.060, 0.0), sill, "sill_slope")
    box((1.98, 0.018, 0.02), (0.0, -0.082, 0.292), alu_d, name="sill_drip")
    box((1.80, 0.02, 0.02), (0.0, -0.070, 0.230), alu_d, name="sill_groove")
    for sx in (-0.78, 0.78):
        box((0.08, 0.12, 0.18), (sx, -0.090, 0.10), sill, name="corbel")
    # 窗台滴水孔
    for sx in (-0.45, 0.45):
        box((0.09, 0.010, 0.008), (sx, -0.042, 0.298), rubber, name="sill_slot")
    # 顶部披水
    box((1.90, 0.020, 0.14), (0.0, 1.508, 0.075), alu_d, name="head_flash")
    # 拉手
    box((0.10, 0.022, 0.022), (-0.60, 0.985, 0.135), alu_d, name="handle")
    box((0.022, 0.06, 0.022), (-0.645, 0.960, 0.115), alu_d, name="handle_lug")
    box((0.10, 0.022, 0.022), (0.60, 0.985, 0.135), alu_d, name="handle")
    box((0.022, 0.06, 0.022), (0.645, 0.960, 0.115), alu_d, name="handle_lug")
    # 预埋锚件
    for (ax, ay) in ((-0.88, 1.44), (0.88, 1.44), (-0.88, 0.02), (0.88, 0.02)):
        box((0.09, 0.09, 0.015), (ax, ay, 0.128), alu_d, name="anchor")


# ---------------------------------------------------------------- 8 办公楼玻璃门

def build_office_door():
    alu = mat("od_alu", (0.480, 0.495, 0.505), metal=1.0, rough=0.36)
    alu_d = mat("od_alu_dark", (0.280, 0.290, 0.298), metal=0.9, rough=0.42)
    glass = mat("od_glass", (0.170, 0.205, 0.205), metal=0.3, rough=0.12)
    steel = mat("od_steel", (0.520, 0.530, 0.540), metal=1.0, rough=0.30)
    rubber = mat("od_rubber", (0.055, 0.055, 0.058), rough=0.88)
    stone = mat("od_threshold", (0.340, 0.335, 0.320), rough=0.9)

    # 门框
    box((0.09, 2.40, 0.18), (-0.855, 1.20, 0.09), alu, name="jamb")
    box((0.09, 2.40, 0.18), (0.855, 1.20, 0.09), alu, name="jamb")
    box((1.80, 0.09, 0.18), (0.0, 2.355, 0.09), alu, name="head")
    box((1.80, 0.03, 0.22), (0.0, 0.015, 0.11), stone, name="threshold")
    box((1.62, 0.008, 0.10), (0.0, 0.031, 0.11), steel, name="threshold_strip")
    # 上部亮子
    box((1.62, 0.03, 0.12), (0.0, 2.190, 0.06), alu, name="transom_bar")
    glass_quad([(-0.80, 2.110, 0.075), (0.80, 2.110, 0.075), (0.80, 2.315, 0.075), (-0.80, 2.315, 0.075)],
               0.015, glass, "transom_glass")

    # 双扇门：梃 + 上下冒头 + 玻璃
    for sx in (-1.0, 1.0):
        cx = 0.415 * sx
        box((0.06, 2.07, 0.06), (cx - 0.36 * sx, 1.115, 0.075), alu, name="leaf_stile")
        box((0.06, 2.07, 0.06), (cx + 0.34 * sx, 1.115, 0.075), alu, name="leaf_stile")
        box((0.74, 0.09, 0.06), (cx, 2.075, 0.075), alu, name="leaf_rail_top")
        box((0.74, 0.26, 0.06), (cx, 0.20, 0.075), alu, name="leaf_rail_bottom")
        box((0.74, 0.10, 0.06), (cx, 1.86, 0.075), alu, name="leaf_rail_mid")
        box((0.74, 0.045, 0.055), (cx, 1.07, 0.075), alu, name="leaf_rail_mid2")
        glass_quad([(cx - 0.33, 0.34, 0.075), (cx + 0.33, 0.34, 0.075),
                    (cx + 0.33, 1.80, 0.075), (cx - 0.33, 1.80, 0.075)], 0.014, glass, "leaf_glass")
        box((0.70, 0.10, 0.02), (cx, 0.16, 0.108), steel, name="kick_plate")
        # 合页三枚
        for hy in (0.45, 1.10, 1.85):
            box((0.035, 0.16, 0.075), (0.762 * sx, hy, 0.075), steel, name="hinge")
        # 竖向拉手（内外各一）
        for zz in (0.135, 0.02):
            cyl(0.016, 0.42, (cx + 0.26 * sx, 1.06, zz), steel, rot=(0.0, 0.0, 0.0), verts=10, name="pull")
            for yy in (0.88, 1.24):
                box((0.03, 0.03, 0.06), (cx + 0.26 * sx, yy, (zz + 0.075) * 0.5), steel, name="pull_lug")
    # 中缝胶条
    box((0.02, 2.05, 0.05), (0.0, 1.115, 0.075), rubber, name="joint_seal")

    # 闭门器（右扇上）
    box((0.30, 0.09, 0.09), (0.60, 1.98, 0.135), alu_d, name="closer")
    beam((0.75, 1.98, 0.135), (0.30, 1.86, 0.16), 0.03, 0.03, alu_d, "closer_arm")
    # 门楣 + 雨檐
    box((1.95, 0.16, 0.26), (0.0, 2.48, 0.13), alu_d, name="lintel")
    box((2.00, 0.03, 0.30), (0.0, 2.575, 0.15), alu_d, name="lintel_top")
    box((2.00, 0.02, 0.02), (0.0, 2.40, 0.262), rubber, name="lintel_shadow")
    # 门牌
    box((0.26, 0.12, 0.02), (-1.12, 1.55, 0.012), steel, name="room_plate")
    box((0.18, 0.03, 0.008), (-1.12, 1.58, 0.024), alu_d, name="room_plate_line") 


# ---------------------------------------------------------------- 9 装卸雨棚

def build_dock_canopy():
    steel = mat("c_steel", (0.175, 0.180, 0.185), metal=0.80, rough=0.48)
    steel_d = mat("c_steel_dark", (0.105, 0.110, 0.112), metal=0.85, rough=0.45)
    deck = mat("c_deck", (0.250, 0.258, 0.258), metal=0.55, rough=0.60)
    deck_d = mat("c_deck_dark", (0.185, 0.192, 0.194), metal=0.55, rough=0.62)
    gutter = mat("c_gutter", (0.220, 0.228, 0.230), metal=0.7, rough=0.55)
    rust = mat("c_rust", (0.195, 0.135, 0.095), rough=0.90)
    yellow = mat("c_yellow", (0.57, 0.43, 0.11), rough=0.78)
    lamp = mat("c_lamp", (0.95, 0.88, 0.70), rough=0.40, emit=(1.0, 0.86, 0.60), strength=3.0)

    Y_TOP_W, Y_TOP_E = 1.35, 1.00
    Y_BOT_W, Y_BOT_E = 0.55, 0.35
    Z_E = 4.00

    # 墙梁
    box((5.10, 0.30, 0.26), (0.0, 1.35, 0.13), steel, name="wall_beam")
    for sx in (-2.2, -0.75, 0.75, 2.2):
        box((0.10, 0.10, 0.03), (sx, 1.35, 0.275), steel_d, name="wall_bolt")
    # 两榀桁架
    for sx in (-2.35, 2.35):
        beam((sx, Y_TOP_W, 0.03), (sx, Y_TOP_E, Z_E), 0.12, 0.14, steel, "chord_top")
        beam((sx, Y_BOT_W, 0.03), (sx, Y_BOT_E, Z_E), 0.11, 0.11, steel, "chord_bot")
        box((0.20, 0.26, 0.12), (sx, Y_TOP_W - 0.03, 0.22), steel_d, name="chord_gusset")
        for zz, frac in ((1.0, 0.25), (2.0, 0.50), (3.0, 0.75), (Z_E, 1.0)):
            yt = Y_TOP_W + (Y_TOP_E - Y_TOP_W) * frac
            yb = Y_BOT_W + (Y_BOT_E - Y_BOT_W) * frac
            beam((sx, yb, zz), (sx, yt, zz), 0.07, 0.07, steel, "web_post")
        for (z0, z1) in ((0.03, 1.0), (1.0, 2.0), (2.0, 3.0), (3.0, Z_E)):
            f0 = (z0 - 0.03) / (Z_E - 0.03)
            f1 = (z1 - 0.03) / (Z_E - 0.03)
            beam((sx, Y_BOT_W + (Y_BOT_E - Y_BOT_W) * f0, z0),
                 (sx, Y_TOP_W + (Y_TOP_E - Y_TOP_W) * f1, z1), 0.055, 0.055, steel_d, "web_diag")
    # 檩条
    for frac in (0.15, 0.45, 0.75, 1.0):
        y = Y_TOP_W + (Y_TOP_E - Y_TOP_W) * frac - 0.07
        z = 0.03 + (Z_E - 0.03) * frac
        beam((-2.45, y, z), (2.45, y, z), 0.08, 0.10, steel, "purlin")

    def top_y(zz):
        return Y_TOP_W + (Y_TOP_E - Y_TOP_W) * (zz - 0.03) / (Z_E - 0.03)

    # 榀间剪刀撑（在檩条下方穿过，仰视时屋面也有结构层次）
    for (za, zb_) in ((0.90, 2.70),):
        beam((-2.30, top_y(za) - 0.16, za), (2.30, top_y(zb_) - 0.16, zb_), 0.045, 0.045, steel_d, "roof_brace")
        beam((2.30, top_y(za) - 0.16, za), (-2.30, top_y(zb_) - 0.16, zb_), 0.045, 0.045, steel_d, "roof_brace")

    # 顶板（外挑 0.15）+ 压型肋
    poly3d([(-2.60, Y_TOP_W + 0.02, 0.02), (2.60, Y_TOP_W + 0.02, 0.02),
            (2.60, Y_TOP_E + 0.02, 4.15), (-2.60, Y_TOP_E + 0.02, 4.15)], (0.0, -0.05, 0.0), deck, "roof_deck")
    for i in range(9):
        x = -2.50 + 0.625 * i
        beam((x, Y_TOP_W + 0.075, 0.05), (x, Y_TOP_E + 0.075, 4.12), 0.07, 0.045, deck_d, "roof_rib")
    # 檐口封边
    beam((-2.62, Y_TOP_E + 0.03, 4.15), (2.62, Y_TOP_E + 0.03, 4.15), 0.05, 0.16, deck_d, "fascia")
    # 檐口前沿的黄黑警示条
    for i in range(10):
        hx = -2.34 + 0.52 * i
        beam((hx - 0.15, 1.10, 4.18), (hx + 0.15, 0.96, 4.18), 0.004, 0.055, yellow, "fascia_hazard")
    # 雨棚下的条形灯（挂在中间那根檩条下）
    yb_l = top_y(1.82) - 0.155
    box((1.15, 0.07, 0.11), (0.0, yb_l, 1.82), steel_d, name="canopy_lamp")
    box((1.05, 0.018, 0.075), (0.0, yb_l - 0.044, 1.82), lamp, name="canopy_lamp_glow")

    # 排水沟
    box((5.30, 0.03, 0.22), (0.0, Y_TOP_E - 0.06, 4.22), gutter, name="gutter_bot")
    box((5.30, 0.14, 0.03), (0.0, Y_TOP_E + 0.01, 4.10), gutter, name="gutter_in")
    box((5.30, 0.14, 0.03), (0.0, Y_TOP_E + 0.01, 4.34), gutter, name="gutter_out")
    for sx in (-1.0, 1.0):
        box((0.05, 0.16, 0.24), (2.64 * sx, Y_TOP_E - 0.02, 4.22), gutter, name="gutter_cap")
    # 檐沟两端的落水口（短管插进檐沟，不再悬空在半空）
    for sx in (-2.28, 2.28):
        cyl(0.055, 0.18, (sx, Y_TOP_E - 0.12, 4.22), gutter, verts=10, name="gutter_outlet")
        cyl(0.042, 0.20, (sx, Y_TOP_E - 0.26, 4.22), steel_d, verts=10, name="outlet_stub")

    # 两根斜撑
    for sx in (-1.0, 1.0):
        beam((2.05 * sx, 0.05, 0.05), (2.05 * sx, Y_BOT_W - 0.03, 2.30), 0.13, 0.13, steel, "brace")
        box((0.16, 0.14, 0.12), (2.05 * sx, 0.09, 0.06), steel_d, name="brace_shoe")
        box((0.14, 0.12, 0.14), (2.05 * sx, Y_BOT_W - 0.02, 2.30), steel_d, name="brace_clamp")
    # 墙梁正面的短锈水
    for (sx, ww) in ((-1.78, 0.10), (-0.85, 0.06), (0.85, 0.09)):
        streak(sx, 1.325, ww, 0.09, 0.261, rust, name="beam_rust")


# ---------------------------------------------------------------- 10 门卫室

def build_guard_booth():
    wallm = mat("g_wall", (0.430, 0.418, 0.392), rough=0.93)
    wall_d = mat("g_wall_dark", (0.340, 0.330, 0.310), rough=0.94)
    conc = mat("g_concrete", (0.320, 0.315, 0.300), rough=0.95)
    conc_d = mat("g_concrete_dark", (0.235, 0.232, 0.222), rough=0.96)
    band = mat("g_band", (0.215, 0.225, 0.215), rough=0.90)
    roofm = mat("g_roof", (0.270, 0.275, 0.272), metal=0.4, rough=0.70)
    frame = mat("g_frame", (0.430, 0.445, 0.450), metal=0.85, rough=0.42)
    glass = mat("g_glass", (0.150, 0.190, 0.195), metal=0.35, rough=0.16)
    door_m = mat("g_door", (0.290, 0.310, 0.300), metal=0.6, rough=0.55)
    steel = mat("g_steel", (0.170, 0.175, 0.178), metal=0.8, rough=0.45)
    lamp = mat("g_lamp", (0.95, 0.90, 0.78), rough=0.4, emit=(1.0, 0.88, 0.62), strength=6.0)
    rust = mat("g_rust", (0.200, 0.140, 0.100), rough=0.90)

    H = 3.20
    # 基础与地坪
    box((10.20, 0.25, 7.70), (0.0, 0.125, 0.0), conc, name="plinth")
    box((10.30, 0.06, 7.80), (0.0, 0.265, 0.0), conc_d, name="plinth_cap")

    # 墙体（含门窗洞）
    wall_cells("x", 3.65, 0.20, -5.0, 5.0, 0.25, H,
               [(-3.40, -0.40, 1.30, 2.50), (1.55, 2.65, 0.25, 2.45)], wallm, "wall_front")
    wall_cells("x", -3.65, 0.20, -5.0, 5.0, 0.25, H, [], wallm, "wall_back")
    wall_cells("z", -4.90, 0.20, -3.55, 3.55, 0.25, H, [(-1.20, 0.80, 1.30, 2.50)], wallm, "wall_left")
    wall_cells("z", 4.90, 0.20, -3.55, 3.55, 0.25, H, [(-1.20, 0.80, 1.30, 2.50)], wallm, "wall_right")

    # 墙角壁柱
    for sx in (-1.0, 1.0):
        for sz in (-1.0, 1.0):
            box((0.24, H - 0.25, 0.24), (4.89 * sx, (H + 0.25) * 0.5, 3.64 * sz), wall_d, name="corner_pilaster")

    # 外墙色带（正面在门洞处断开，不能横穿门洞悬空）
    box((10.00, 0.22, 0.02), (0.0, 1.18, -3.755), band, name="band")
    box((6.55, 0.22, 0.02), (-1.725, 1.18, 3.755), band, name="band")
    box((2.35, 0.22, 0.02), (3.825, 1.18, 3.755), band, name="band")
    for sx in (-1.0, 1.0):
        box((0.02, 0.22, 7.30), (4.995 * sx, 1.18, 0.0), band, name="band")

    # 平屋顶 + 女儿墙 + 压顶
    box((10.20, 0.10, 7.70), (0.0, 3.25, 0.0), roofm, name="roof_slab")
    for sz in (-1.0, 1.0):
        box((10.24, 0.12, 0.14), (0.0, 3.26, 3.72 * sz), wall_d, name="parapet")
        box((10.30, 0.04, 0.20), (0.0, 3.34, 3.72 * sz), roofm, name="parapet_cap")
    for sx in (-1.0, 1.0):
        box((0.14, 0.12, 7.28), (4.96 * sx, 3.26, 0.0), wall_d, name="parapet")
        box((0.20, 0.04, 7.34), (4.96 * sx, 3.34, 0.0), roofm, name="parapet_cap")
    # 女儿墙溢流口（从前檐口伸出）
    for sx in (-4.45, 4.45):
        cyl(0.05, 0.26, (sx, 3.25, 3.84), steel, rot=(HALF, 0.0, 0.0), verts=10, name="overflow_scupper")

    # 正面窗（推拉窗 3.0 x 1.2；窗洞 x -3.40..-0.40，y 1.30..2.50，必须落在前墙 z=3.75 上）
    WX = -1.90
    WZ = 3.70
    box((3.08, 0.08, 0.16), (WX, 2.54, WZ), frame, name="win_head")
    box((3.08, 0.08, 0.16), (WX, 1.26, WZ), frame, name="win_sill_frame")
    for sx in (-1.0, 1.0):
        box((0.08, 1.20, 0.16), (WX + 1.48 * sx, 1.90, WZ), frame, name="win_jamb")
    for sx in (-0.49, 0.0, 0.49):
        box((0.07 if sx == 0.0 else 0.055, 1.24, 0.13), (WX + sx, 1.90, WZ), frame, name="win_mullion")
    for i in range(4):
        x0 = WX - 1.44 + 0.73 * i
        glass_quad([(x0, 1.32, 3.722), (x0 + 0.70, 1.32, 3.722),
                    (x0 + 0.70, 2.48, 3.722), (x0, 2.48, 3.722)], 0.015, glass, "win_glass")
    box((3.20, 0.06, 0.26), (WX, 1.205, 3.88), conc_d, name="win_counter")
    box((3.10, 0.025, 0.03), (WX, 1.305, 3.785), frame, name="win_bead")
    box((3.14, 0.035, 0.045), (WX, 2.585, 3.775), steel, name="win_drip")

    # 侧面窗 2.0 x 1.2
    for sx in (-1.0, 1.0):
        for sz in (1.0,):
            box((0.14, 0.08, 2.06), (4.92 * sx, 2.54, -0.20), frame, name="swin_head")
            box((0.14, 0.08, 2.06), (4.92 * sx, 1.26, -0.20), frame, name="swin_sill")
            box((0.14, 1.28, 0.08), (4.92 * sx, 1.90, -1.24), frame, name="swin_jamb")
            box((0.14, 1.28, 0.08), (4.92 * sx, 1.90, 0.84), frame, name="swin_jamb")
            glass_quad([(4.955 * sx, 1.34, -1.20), (4.955 * sx, 1.34, 0.80),
                        (4.955 * sx, 2.46, 0.80), (4.955 * sx, 2.46, -1.20)], 0.015, glass, "swin_glass")
            box((0.24, 0.06, 2.16), (4.90 * sx, 1.21, -0.20), conc_d, name="swin_counter")

    # 门（1.1 x 2.2；门洞 x 1.55..2.65，y 0.25..2.45，同样落在前墙上）
    DX = 2.10
    DZ = 3.70
    box((1.16, 0.10, 0.20), (DX, 2.50, DZ), frame, name="door_head")
    for sx in (1.0, -1.0):
        box((0.10, 2.22, 0.20), (DX + 0.55 * sx, 1.36, DZ), frame, name="door_jamb")
    box((1.00, 2.14, 0.06), (DX, 1.34, DZ), door_m, bevel=0.01, name="door_leaf")
    glass_quad([(1.78, 1.75, 3.733), (2.42, 1.75, 3.733), (2.42, 2.30, 3.733), (1.78, 2.30, 3.733)],
               0.012, glass, "door_glass")
    box((0.05, 0.34, 0.03), (2.52, 1.10, 3.755), steel, name="door_handle")
    box((0.03, 0.06, 0.06), (2.52, 1.10, 3.725), steel, name="handle_lug")
    box((0.90, 0.10, 0.02), (DX, 0.30, 3.735), steel, name="kick_plate")
    box((1.60, 0.14, 0.55), (2.10, 0.06, 3.95), conc, name="step")
    box((1.70, 0.05, 0.60), (2.10, 0.135, 3.93), conc_d, name="step_cap")

    # 门口雨棚
    poly3d([(1.05, 2.62, 3.70), (3.15, 2.62, 3.70), (3.15, 2.48, 4.78), (1.05, 2.48, 4.78)],
           (0.0, -0.05, 0.0), roofm, "door_canopy")
    for sx in (1.30, 2.90):
        beam((sx, 2.44, 3.72), (sx, 2.58, 4.60), 0.05, 0.05, steel, "canopy_brace")
    box((2.14, 0.05, 0.06), (2.10, 2.62, 3.73), steel, name="canopy_flash")

    # 门灯、门牌、落水管
    box((0.22, 0.10, 0.10), (0.95, 2.85, 3.80), steel, name="lamp_bracket")
    box((0.26, 0.14, 0.14), (0.95, 2.75, 3.88), lamp, name="lamp")
    box((1.10, 0.30, 0.04), (2.10, 2.78, 3.78), conc_d, name="booth_sign")
    for i in range(3):
        box((0.80 - i * 0.16, 0.03, 0.01), (2.10, 2.83 - i * 0.06, 3.805), steel, name="sign_line")
    # 落水管从前墙角柱旁绕出来（原位置埋在壁柱/墙体里，外面根本看不见）
    cyl(0.045, 2.86, (4.70, 1.73, 3.80), steel, verts=10, name="downpipe")
    box((0.17, 0.16, 0.16), (4.70, 3.10, 3.83), steel, name="pipe_hopper")
    for yb in (0.70, 1.60, 2.60):
        box((0.14, 0.04, 0.08), (4.70, yb, 3.80), steel, name="pipe_clip")
    cyl(0.045, 0.26, (4.70, 0.18, 3.95), steel, rot=(HALF, 0.0, 0.0), verts=10, name="pipe_shoe")
    # 雨痕（窗台下方与落水管旁，细长渐收）
    for (sx, ytop, ww, hh) in ((-2.95, 1.18, 0.16, 0.36), (-0.90, 1.18, 0.10, 0.26),
                               (1.15, 1.18, 0.12, 0.30), (4.70, 3.02, 0.12, 0.44)):
        streak(sx, ytop, ww, hh, 3.752, rust, name="wall_rust")


# ---------------------------------------------------------------- 11 角楼

def build_corner_tower():
    brick = mat("t_wall", (0.330, 0.278, 0.238), rough=0.94)
    brick_d = mat("t_wall_dark", (0.255, 0.212, 0.180), rough=0.95)
    stone = mat("t_stone", (0.400, 0.392, 0.370), rough=0.90)
    stone_d = mat("t_stone_dark", (0.300, 0.295, 0.278), rough=0.92)
    frame = mat("t_frame", (0.150, 0.155, 0.158), metal=0.8, rough=0.45)
    glass = mat("t_glass", (0.135, 0.170, 0.175), metal=0.35, rough=0.18)
    steel = mat("t_steel", (0.180, 0.186, 0.190), metal=0.80, rough=0.48)
    steel_r = mat("t_steel_rust", (0.205, 0.140, 0.100), metal=0.4, rough=0.85)
    roofm = mat("t_roof", (0.245, 0.245, 0.240), metal=0.3, rough=0.75)

    # 台基
    box((5.30, 0.40, 5.30), (0.0, 0.20, 0.0), stone_d, name="plinth")
    box((5.36, 0.06, 5.36), (0.0, 0.42, 0.0), stone, name="plinth_cap")

    H1 = 7.05
    # 四面墙（下段实墙 + 两层窗洞）
    holes_f = [(-0.55, 0.55, 0.40, 2.50),
               (-0.80, 0.80, 3.80, 5.40), (-0.80, 0.80, 5.80, 6.90)]
    wall_cells("z", 2.35, 0.30, -2.5, 2.5, 0.40, H1, holes_f, brick, "wall_front")
    wall_cells("x", -2.35, 0.30, -2.5, 2.5, 0.40, H1,
               [(-0.80, 0.80, 3.80, 5.40), (-0.80, 0.80, 5.80, 6.90)], brick, "wall_back")
    wall_cells("z", -2.35, 0.30, -2.2, 2.2, 0.40, H1,
               [(-0.80, 0.80, 3.80, 5.40), (-0.80, 0.80, 5.80, 6.90)], brick, "wall_left")
    wall_cells("x", 2.35, 0.30, -2.2, 2.2, 0.40, H1,
               [(-0.80, 0.80, 3.80, 5.40), (-0.80, 0.80, 5.80, 6.90)], brick, "wall_right")

    # 四角石柱（通高）
    for sx in (-1.0, 1.0):
        for sz in (-1.0, 1.0):
            box((0.34, 8.55, 0.34), (2.33 * sx, 4.68, 2.33 * sz), stone, name="corner_column")
    # 腰线两道
    for y in (3.60, 7.05):
        for sz in (-1.0, 1.0):
            box((5.12, 0.16, 0.08), (0.0, y, 2.54 * sz), stone, name="string_course")
        for sx in (-1.0, 1.0):
            box((0.08, 0.16, 4.92), (2.54 * sx, y, 0.0), stone, name="string_course")

    # 四面的窗：窗扇移到墙外皮附近，补侧挺、横档、石窗台与窗楣
    for (axis, at) in (("x", 2.35), ("x", -2.35), ("z", 2.35), ("z", -2.35)):
        so = 1.0 if at > 0 else -1.0
        wa = so * 2.47
        for (y0, y1) in ((3.80, 5.40), (5.80, 6.90)):
            ym = (y0 + y1) * 0.5
            if axis == "x":
                glass_quad([(-0.78, y0 + 0.06, wa), (0.78, y0 + 0.06, wa),
                            (0.78, y1 - 0.05, wa), (-0.78, y1 - 0.05, wa)], 0.02, glass, "tower_glass")
                box((1.66, 0.06, 0.10), (0.0, y1 - 0.02, wa), frame, name="win_frame")
                box((1.66, 0.06, 0.10), (0.0, y0 + 0.02, wa), frame, name="win_frame")
                for sx in (-1.0, 1.0):
                    box((0.06, y1 - y0, 0.09), (0.80 * sx, ym, wa), frame, name="win_frame")
                box((0.05, y1 - y0, 0.08), (0.0, ym, wa), frame, name="win_mullion")
                box((1.56, 0.04, 0.08), (0.0, ym, wa), frame, name="win_transom")
                box((1.92, 0.10, 0.20), (0.0, y0 - 0.055, 2.545 * so), stone_d, name="win_sill")
            else:
                glass_quad([(wa, y0 + 0.06, -0.78), (wa, y0 + 0.06, 0.78),
                            (wa, y1 - 0.05, 0.78), (wa, y1 - 0.05, -0.78)], 0.02, glass, "tower_glass")
                box((0.10, 0.06, 1.66), (wa, y1 - 0.02, 0.0), frame, name="win_frame")
                box((0.10, 0.06, 1.66), (wa, y0 + 0.02, 0.0), frame, name="win_frame")
                for sz in (-1.0, 1.0):
                    box((0.09, y1 - y0, 0.06), (wa, ym, 0.80 * sz), frame, name="win_frame")
                box((0.08, y1 - y0, 0.05), (wa, ym, 0.0), frame, name="win_mullion")
                box((0.08, 0.04, 1.56), (wa, ym, 0.0), frame, name="win_transom")
                box((0.20, 0.10, 1.92), (2.545 * so, y0 - 0.055, 0.0), stone_d, name="win_sill")
    # 窗台端头的流锈
    for (sx, ytop, hh) in ((-0.96, 3.70, 0.52), (0.92, 3.70, 0.34), (0.97, 5.70, 0.38), (-0.95, 5.70, 0.24)):
        streak(sx, ytop, 0.065, hh, 2.501, steel_r, name="wall_rust")

    # 顶部瞭望窗带 7.15 - 8.15
    for sz in (-1.0, 1.0):
        glass_quad([(-2.30, 7.15, 2.35 * sz), (2.30, 7.15, 2.35 * sz),
                    (2.30, 8.15, 2.35 * sz), (-2.30, 8.15, 2.35 * sz)], 0.02, glass, "lookout_glass")
        box((4.70, 0.08, 0.12), (0.0, 7.12, 2.35 * sz), frame, name="lookout_sill")
        box((4.70, 0.18, 0.12), (0.0, 8.19, 2.35 * sz), frame, name="lookout_head")
        for i in range(7):
            x = -2.30 + 0.766 * i
            box((0.07, 1.00, 0.10), (x, 7.65, 2.35 * sz), frame, name="lookout_mullion")
    for sx in (-1.0, 1.0):
        glass_quad([(2.35 * sx, 7.15, -2.30), (2.35 * sx, 7.15, 2.30),
                    (2.35 * sx, 8.15, 2.30), (2.35 * sx, 8.15, -2.30)], 0.02, glass, "lookout_glass")
        box((0.12, 0.08, 4.70), (2.35 * sx, 7.12, 0.0), frame, name="lookout_sill")
        box((0.12, 0.18, 4.70), (2.35 * sx, 8.19, 0.0), frame, name="lookout_head")
        for i in range(7):
            z = -2.30 + 0.766 * i
            box((0.10, 1.00, 0.07), (2.35 * sx, 7.65, z), frame, name="lookout_mullion")

    # 女儿墙 + 压顶
    for sz in (-1.0, 1.0):
        box((5.10, 0.90, 0.30), (0.0, 8.70, 2.35 * sz), brick, name="parapet")
        box((5.20, 0.10, 0.40), (0.0, 9.20, 2.35 * sz), stone, name="coping")
    for sx in (-1.0, 1.0):
        box((0.30, 0.90, 4.50), (2.35 * sx, 8.70, 0.0), brick, name="parapet")
        box((0.40, 0.10, 4.60), (2.35 * sx, 9.20, 0.0), stone, name="coping")
    box((4.60, 0.12, 4.60), (0.0, 8.80, 0.0), roofm, name="roof_slab")
    # 屋面检修口与通风立管（补屋顶剪影）
    box((0.82, 0.12, 0.82), (1.15, 8.86, 1.10), roofm, name="roof_hatch")
    box((0.90, 0.05, 0.90), (1.15, 8.945, 1.10), steel, name="roof_hatch_cap")
    cyl(0.085, 0.62, (-1.20, 9.11, -0.95), steel, verts=10, name="vent_stack")
    cyl(0.15, 0.045, (-1.20, 9.42, -0.95), steel, verts=10, name="vent_cap")

    # 外挂钢梯（后墙 -Z 面）
    LZ = -2.56
    for sx in (-1.0, 1.0):
        box((0.06, 8.90, 0.06), (0.30 * sx, 4.90, LZ), steel, name="ladder_rail")
    for i in range(24):
        y = 0.75 + 0.36 * i
        box((0.66, 0.035, 0.035), (0.0, y, LZ), steel, name="ladder_rung")
    for y in (1.20, 3.00, 4.80, 6.60, 8.40):
        box((0.70, 0.06, 0.14), (0.0, y, -2.46), steel, name="ladder_standoff")
    # 顶部平台与护圈
    box((0.90, 0.06, 0.80), (0.0, 9.02, -2.10), steel, name="ladder_platform")
    for xs in (-1.0, 1.0):
        box((0.05, 0.60, 0.05), (0.42 * xs, 9.32, -2.46), steel, name="platform_rail")
        box((0.05, 0.60, 0.05), (0.42 * xs, 9.32, -1.74), steel, name="platform_rail")
    box((0.90, 0.05, 0.05), (0.0, 9.62, -2.46), steel, name="platform_rail")
    # 梯子锈迹
    for (yy, hh) in ((2.20, 0.9), (5.40, 1.4)):
        stain([(-0.35, yy), (0.35, yy), (0.30, yy + hh), (-0.30, yy + hh)], -2.585, steel_r)
    # 首层门（钢门）
    box((1.02, 2.02, 0.06), (0.0, 1.46, 2.52), brick_d, name="tower_door")
    box((1.10, 0.10, 0.12), (0.0, 2.52, 2.54), frame, name="tower_door_head")
    for sx in (-1.0, 1.0):
        box((0.08, 2.06, 0.12), (0.57 * sx, 1.48, 2.54), frame, name="tower_door_jamb")
    box((0.05, 0.26, 0.05), (0.38, 1.10, 2.60), steel, name="tower_door_handle")
    box((1.40, 0.12, 0.45), (0.0, 0.06, 2.72), stone_d, name="tower_step")


# ---------------------------------------------------------------- 12 厂房招牌

FONT = {
    "F": ("111", "100", "110", "100", "100"),
    "A": ("010", "101", "111", "101", "101"),
    "C": ("111", "100", "100", "100", "111"),
    "T": ("111", "010", "010", "010", "010"),
    "O": ("111", "101", "101", "101", "111"),
    "R": ("110", "101", "110", "101", "101"),
    "Y": ("101", "101", "010", "010", "010"),
    "W": ("101", "101", "101", "101", "111"),
    "K": ("101", "101", "110", "101", "101"),
    "S": ("111", "100", "111", "001", "111"),
    "0": ("111", "101", "101", "101", "111"),
    "4": ("101", "101", "111", "001", "001"),
}


def build_factory_sign():
    panel_m = mat("s_panel", (0.245, 0.230, 0.205), rough=0.90)
    panel_d = mat("s_panel_dark", (0.170, 0.160, 0.145), rough=0.92)
    frame = mat("s_frame", (0.130, 0.135, 0.138), metal=0.75, rough=0.50)
    letter = mat("s_letter", (0.620, 0.610, 0.575), metal=0.35, rough=0.55)
    rust = mat("s_rust", (0.225, 0.140, 0.090), rough=0.92)
    rust_d = mat("s_rust_dark", (0.125, 0.082, 0.055), rough=0.94)
    steel = mat("s_steel", (0.190, 0.195, 0.198), metal=0.80, rough=0.48)

    # 面板（离墙 0.10）
    box((6.00, 1.20, 0.09), (0.0, 0.60, 0.145), panel_m, bevel=0.01, name="sign_panel")
    # 边框
    box((6.06, 0.07, 0.11), (0.0, 1.185, 0.145), frame, name="frame_top")
    box((6.06, 0.07, 0.11), (0.0, 0.015, 0.145), frame, name="frame_bottom")
    for sx in (-1.0, 1.0):
        box((0.07, 1.20, 0.11), (2.985 * sx, 0.60, 0.145), frame, name="frame_side")
    for sx in (-2.75, -0.92, 0.92, 2.75):
        for sy in (0.12, 1.08):
            box((0.07, 0.07, 0.02), (sx, sy, 0.192), frame, name="frame_bolt")

    # 锈蚀：先把边角小块锈斑压暗，再从螺栓/上框垂下细锈水（不再是大块橙色贴纸）
    stain([(-2.94, 0.05), (-2.52, 0.06), (-2.60, 0.26), (-2.72, 0.34), (-2.92, 0.27)], 0.191, rust)
    stain([(2.42, 0.96), (2.90, 0.90), (2.96, 1.14), (2.60, 1.16)], 0.191, rust)
    stain([(-2.86, 0.08), (-2.58, 0.09), (-2.66, 0.22), (-2.82, 0.24)], 0.1908, rust_d)
    for (sx, ww, hh, ln) in ((-2.58, 0.13, 0.46, 0.01), (-1.42, 0.07, 0.28, -0.01), (-0.06, 0.10, 0.36, 0.02),
                             (1.02, 0.06, 0.22, -0.01), (2.06, 0.12, 0.42, 0.01), (2.72, 0.08, 0.30, 0.0)):
        streak(sx, 1.155, ww, hh, 0.191, rust, lean=ln, name="sign_streak")

    # 立体字块 FACTORY
    px = 0.155
    adv = 3 * px + 0.14
    text = "FACTORY"
    total = len(text) * adv - 0.14
    x0 = -total * 0.5
    y_base = (1.20 - 5 * px) * 0.5 - 0.02
    for ch in text:
        rows = FONT[ch]
        for r, row in enumerate(rows):
            c = 0
            while c < 3:
                if row[c] == "1":
                    c2 = c
                    while c2 < 3 and row[c2] == "1":
                        c2 += 1
                    w = (c2 - c) * px
                    cx = x0 + c * px + w * 0.5
                    cy = y_base + (4 - r) * px + px * 0.5
                    box((w - 0.012, px - 0.012, 0.065), (cx, cy, 0.225), letter, name="letter")
                    c = c2
                else:
                    c += 1
        x0 += adv

    # 小字行：用同一套点阵字写出「WORKS 04」
    spx = 0.052
    sadv = 3 * spx + 0.044
    cx = -0.76
    for ch in "WORKS 04":
        if ch == " ":
            cx += sadv * 0.55
            continue
        rows = FONT[ch]
        for r, row in enumerate(rows):
            c = 0
            while c < 3:
                if row[c] == "1":
                    c2 = c
                    while c2 < 3 and row[c2] == "1":
                        c2 += 1
                    w = (c2 - c) * spx
                    box((w - 0.006, spx - 0.006, 0.012),
                        (cx + c * spx + w * 0.5, 0.095 + (4 - r) * spx + spx * 0.5, 0.196),
                        letter, name="sub_text")
                    c = c2
                else:
                    c += 1
        cx += sadv
    # 面板背后的两条加强横档（斜看时不再是悬空的一张板）
    for by in (0.26, 0.94):
        box((5.82, 0.05, 0.055), (0.0, by, 0.075), steel, name="back_rail")

    # 支架：三组托架 + 斜撑 + 底部支腿
    for sx in (-2.20, 0.0, 2.20):
        box((0.12, 0.10, 0.12), (sx, 0.95, 0.06), steel, name="bracket")
        box((0.12, 0.10, 0.12), (sx, 0.25, 0.06), steel, name="bracket")
        beam((sx, 0.20, 0.02), (sx, 0.86, 0.10), 0.06, 0.06, steel, "bracket_diag")
        box((0.10, 0.10, 0.02), (sx, 0.95, 0.005), frame, name="bracket_plate")
    for sx in (-2.55, 2.55):
        box((0.10, 0.30, 0.10), (sx, 0.15, 0.05), frame, name="leg")
    # 底沿滴水
    box((6.02, 0.03, 0.03), (0.0, 0.005, 0.195), frame, name="drip")


KIT = (
    ("hall_wall_panel", build_hall_wall_panel),
    ("hall_window", build_hall_window),
    ("hall_roller_door", build_hall_roller_door),
    ("hall_roof_unit", build_hall_roof_unit),
    ("hall_pipe_rack", build_hall_pipe_rack),
    ("office_wall_panel", build_office_wall_panel),
    ("office_window", build_office_window),
    ("office_door", build_office_door),
    ("dock_canopy", build_dock_canopy),
    ("guard_booth", build_guard_booth),
    ("corner_tower", build_corner_tower),
    ("factory_sign", build_factory_sign),
)


def main():
    os.makedirs(OUT, exist_ok=True)
    rows = []
    for name, fn in KIT:
        reset()
        fn()
        rows.append(export(name))
    print("")
    print("KIT SUMMARY")
    for (n, kb, tris) in rows:
        print("  %-18s %8.1f KB  tris=%-5d %s" % (n, kb, tris, "OK" if kb > 20 else "TOO SMALL"))
    print("MAX TRIS: %d (%s)" % (max(r[2] for r in rows),
                                 [r[0] for r in rows if r[2] == max(x[2] for x in rows)][0]))


if __name__ == "__main__":
    main()
