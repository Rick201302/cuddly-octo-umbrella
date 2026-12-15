r"""街区建筑外立面构件套件：Blender 生成 14 个独立 GLB。

用法：
    "D:\software\Blender 5.3\blender.exe" --background --python tools/blender/gen_facade_kit.py
输出：assets/maps/models/facade/<name>.glb，一个构件一个文件，代码按名字 load。

坐标（全部 Godot 口径，单位米）：
    用 g2b() 把 Godot 坐标换成 Blender 坐标；导出 GLB 时 Blender 再把 Z-up 转成 glTF 的
    Y-up，两步正好抵消，Godot 里读到的就是这里写的坐标。
    +Y 上，构件正面朝 +Z，原点 = 安装基准点，构件向 +Z 外凸。

原点约定：
    window_surround  洞口中心在墙面 (0,0,0)，洞口 1.2 × 1.5
    door_surround    门槛中心在墙面 (0,0,0)，洞口 1.5 × 2.25
    shop_front       台座底边中点在墙面，2.4 × 2.4（中间橱窗洞口留空）
    band_4m          长度中点、底面在墙面，4.0 × 0.18 × 0.10
    cornice_4m       长度中点、底面在墙面，4.0 × 0.28 × 0.22
    balcony          楼板底面中点在墙面，1.8 × 0.5 × 1.0（牛腿在 y<0，安装时会被墙挡住）
    ac_unit          箱体几何中心在墙面，0.72 × 0.55 × 0.38
    signboard        招牌底边中点在墙面，1.6 × 0.42
    awning           布面靠墙一侧的中点在墙面，2.2 宽 × 0.9 出挑
    fire_escape      竖梯落地点在墙面，1.2 × 3.0，两层平台在 1.05 / 2.10
    downpipe         管底中点在墙面，0.1 直径 × 3.0 高
    roof_tank        支架底面中心（放在屋面上），1.2 × 1.0 × 1.4
    wall_panel_*     板底边中点在墙面，4.0 / 8.0 宽 × 3.0 高 × 0.12 厚

材质：平色 Principled BSDF（base_color + metallic + roughness），不贴图。
每个构件导出前用 join_by_material() 按材质合并，单件三角面控制在 3000 以内。

 留空约定（窗与店面）：window_surround / shop_front 只做洞口外侧的窗套、窗楣、窗台、
 框线与店面外框，**不带玻璃、窗扇和窗棂**。窗洞里的可击碎玻璃（BreakableGlass）与
 可开窗扇（WindowSash）由运行时 tile_kit.gd 的 open_window → _window_glass 生成，
 _facade_window 再把本套件贴在墙外皮；GLB 里再放一块不透明玻璃就会挡住真玻璃，
 打碎或开窗后也挡着。窗套不得侵入洞口净空（window: |x|<0.6, |y|<0.75；
 shop_front: |x|<0.86, 0.51<y<1.96）。tools/blender/facade_review.py 会实检这两点。
"""
import bpy
import bmesh
import math
import os
from mathutils import Vector

ROOT = os.path.abspath(os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", ".."))
OUT = os.path.join(ROOT, "assets", "maps", "models", "facade")

PI = math.pi
HALF = PI * 0.5
MATS = {}


# ---------------------------------------------------------------- 基础工具

def g2b(v):
    return (v[0], -v[2], v[1])


def g2b_size(s):
    return (s[0], s[2], s[1])


def rx(a):
    """Godot 绕 X 轴（+a 让 +Z 那一端往下沉）。只用于单轴旋转。"""
    return (a, 0.0, 0.0)


def ry(a):
    """Godot 绕 Y 轴（偏航）。"""
    return (0.0, 0.0, a)


def rz(a):
    """Godot 绕 Z 轴（横滚）。"""
    return (0.0, -a, 0.0)


def mat(name, color, metal=0.0, rough=0.8):
    if name in MATS:
        return MATS[name]
    m = bpy.data.materials.new(name)
    m.use_nodes = True
    b = m.node_tree.nodes.get("Principled BSDF")
    b.inputs["Base Color"].default_value = (color[0], color[1], color[2], 1.0)
    b.inputs["Metallic"].default_value = metal
    b.inputs["Roughness"].default_value = rough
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


def cyl(radius, depth, loc, material, rot=(0.0, 0.0, 0.0), verts=16, name=""):
    bpy.ops.mesh.primitive_cylinder_add(vertices=verts, radius=radius, depth=depth,
                                        location=g2b(loc), rotation=rot)
    o = bpy.context.active_object
    o.name = name or "cyl"
    o.data.materials.append(material)
    smooth_sides(o)
    return o


def strut(p0, p1, radius, material, verts=8, name=""):
    """Godot 坐标下两点之间的圆杆（斜撑、拉杆、落水管弯头）。"""
    a = Vector(g2b(p0))
    b = Vector(g2b(p1))
    d = b - a
    if d.length < 1e-6:
        return None
    bpy.ops.mesh.primitive_cylinder_add(vertices=verts, radius=radius, depth=d.length,
                                        location=(a + b) / 2.0)
    o = bpy.context.active_object
    o.name = name or "strut"
    o.rotation_euler = d.to_track_quat("Z", "Y").to_euler()
    o.data.materials.append(material)
    smooth_sides(o)
    return o


def cone(r1, r2, depth, loc, material, rot=(0.0, 0.0, 0.0), verts=16, name=""):
    bpy.ops.mesh.primitive_cone_add(vertices=verts, radius1=r1, radius2=r2, depth=depth,
                                    location=g2b(loc), rotation=rot)
    o = bpy.context.active_object
    o.name = name or "cone"
    o.data.materials.append(material)
    smooth_sides(o)
    return o


def torus(major, minor, loc, material, rot=(0.0, 0.0, 0.0), name=""):
    bpy.ops.mesh.primitive_torus_add(major_radius=major, minor_radius=minor,
                                     major_segments=20, minor_segments=6,
                                     location=g2b(loc), rotation=rot)
    o = bpy.context.active_object
    o.name = name or "torus"
    o.data.materials.append(material)
    smooth_sides(o)
    return o


def smooth_sides(o):
    """侧壁（四边面）平滑、端面（ngon）保持平，圆柱看起来才不是多边形柱。"""
    for poly in o.data.polygons:
        if len(poly.vertices) == 4:
            poly.use_smooth = True


def tri_prism(pts, x, thick, material, name=""):
    """Godot (y, z) 平面上的三角形，沿 Godot X 挤出 thick，中心落在 x。
    阳台牛腿、遮阳篷三角侧片这类斜构件用。"""
    verts = []
    for s in (-thick * 0.5, thick * 0.5):
        for (y, z) in pts:
            verts.append(g2b((x + s, y, z)))
    faces = [(0, 1, 2), (3, 4, 5), (0, 1, 4, 3), (1, 2, 5, 4), (2, 0, 3, 5)]
    me = bpy.data.meshes.new(name or "tri")
    me.from_pydata(verts, [], faces)
    me.validate()
    me.update()
    bm = bmesh.new()
    bm.from_mesh(me)
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    bm.to_mesh(me)
    bm.free()
    o = bpy.data.objects.new(name or "tri", me)
    bpy.context.scene.collection.objects.link(o)
    o.data.materials.append(material)
    return o


def taper_box(w0, w1, h, depth, cy, z0, material, name="", cx=0.0):
    """正面看是下宽 w0、上宽 w1 的梯形块（拱心石、柱础），从 z0 起外凸 depth。"""
    y0, y1 = cy - h / 2.0, cy + h / 2.0
    pts = [(-w0 / 2.0, y0), (w0 / 2.0, y0), (w1 / 2.0, y1), (-w1 / 2.0, y1)]
    verts = []
    for zz in (z0, z0 + depth):
        for (dx, yy) in pts:
            verts.append(g2b((cx + dx, yy, zz)))
    faces = [(0, 1, 2, 3), (7, 6, 5, 4), (0, 1, 5, 4), (1, 2, 6, 5), (2, 3, 7, 6), (3, 0, 4, 7)]
    me = bpy.data.meshes.new(name or "taper")
    me.from_pydata(verts, [], faces)
    me.validate()
    me.update()
    bm = bmesh.new()
    bm.from_mesh(me)
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    bm.to_mesh(me)
    bm.free()
    o = bpy.data.objects.new(name or "taper", me)
    bpy.context.scene.collection.objects.link(o)
    o.data.materials.append(material)
    return o


def rect_frame(w, h, bar, depth, z0, cx, cy, material, name=""):
    """以 (cx, cy) 为中心、w × h 的矩形边框，料宽 bar，沿 Z 从 z0 起 depth 深。"""
    box((w, bar, depth), (cx, cy + h / 2 - bar / 2, z0 + depth / 2), material, name=name + "_t")
    box((w, bar, depth), (cx, cy - h / 2 + bar / 2, z0 + depth / 2), material, name=name + "_b")
    box((bar, h - 2 * bar, depth), (cx - w / 2 + bar / 2, cy, z0 + depth / 2), material,
        name=name + "_l")
    box((bar, h - 2 * bar, depth), (cx + w / 2 - bar / 2, cy, z0 + depth / 2), material,
        name=name + "_r")


def reset():
    bpy.ops.wm.read_factory_settings(use_empty=True)
    MATS.clear()


def palette():
    """外墙构件公共色板：水泥、抹灰、石材、钢、帆布。（玻璃由运行时生成，这里不再设玻璃材质。）"""
    return {
        "wall": mat("facade_stucco", (0.50, 0.48, 0.435), rough=0.92),
        "concrete": mat("facade_concrete", (0.40, 0.395, 0.375), rough=0.93),
        "concrete_dark": mat("facade_concrete_dk", (0.29, 0.288, 0.272), rough=0.95),
        "trim": mat("facade_trim", (0.63, 0.615, 0.565), rough=0.72),
        "trim_dark": mat("facade_trim_dk", (0.43, 0.42, 0.39), rough=0.78),
        "stone": mat("facade_stone", (0.50, 0.485, 0.45), rough=0.85),
        "shadow": mat("facade_shadow", (0.16, 0.16, 0.155), rough=0.96),
        "steel": mat("facade_steel", (0.075, 0.08, 0.085), metal=0.85, rough=0.42),
        "galv": mat("facade_galv", (0.40, 0.42, 0.435), metal=1.0, rough=0.35),
        "rust": mat("facade_rust", (0.27, 0.135, 0.075), metal=0.4, rough=0.78),
        "wood": mat("facade_wood", (0.185, 0.115, 0.07), rough=0.6),
        "wood_dark": mat("facade_wood_dk", (0.125, 0.078, 0.048), rough=0.65),
        "wood_trim": mat("facade_wood_trim", (0.225, 0.145, 0.09), rough=0.55),
        "brass": mat("facade_brass", (0.48, 0.36, 0.13), metal=1.0, rough=0.28),
        "canvas": mat("facade_canvas", (0.155, 0.225, 0.175), rough=0.9),
        "canvas_dark": mat("facade_canvas_dk", (0.10, 0.155, 0.12), rough=0.92),
        "plastic": mat("facade_plastic", (0.60, 0.60, 0.56), rough=0.52),
        "plastic_dark": mat("facade_plastic_dk", (0.28, 0.285, 0.275), rough=0.6),
        "rubber": mat("facade_rubber", (0.045, 0.045, 0.05), rough=0.95),
        "sign_face": mat("facade_sign_face", (0.10, 0.115, 0.125), rough=0.55),
        "tank": mat("facade_tank", (0.315, 0.335, 0.315), metal=0.45, rough=0.55),
        "tank_band": mat("facade_tank_band", (0.24, 0.255, 0.24), metal=0.6, rough=0.5),
    }


# ---------------------------------------------------------------- 1 窗套

def build_window_surround():
    """1.2 × 1.5 洞口：内衬、三级窗套、隅石、石窗楣 + 齿饰 + 拱心石、石窗台 + 托石 + 裙板。

    只做洞口外侧的包围件：洞口净空 (|x| < 0.6, |y| < 0.75) 内没有任何几何。玻璃和
    可开窗扇由运行时 tile_kit.gd 的 _window_glass 在洞口内侧生成，这里再画一块
    不透明玻璃或固定窗棂就会把它挡住（见文件头「留空约定」）。
    """
    p = palette()
    W, H = 1.2, 1.5
    hw, hh = W / 2.0, H / 2.0

    # 洞口内衬：只压洞口外沿 0.028（不占净空），正面露一道阴影缝
    rev = 0.028
    box((W + 2 * rev, rev, 0.15), (0, hh + rev / 2, -0.03), p["shadow"], name="win_reveal_t")
    box((W + 2 * rev, rev, 0.15), (0, -hh - rev / 2, -0.03), p["shadow"], name="win_reveal_b")
    box((rev, H, 0.15), (-hw - rev / 2, 0, -0.03), p["shadow"], name="win_reveal_l")
    box((rev, H, 0.15), (hw + rev / 2, 0, -0.03), p["shadow"], name="win_reveal_r")

    # 主窗套：0.10 宽 × 0.065 凸，三面包洞口（下沿落在窗台上）
    cw, cd = 0.10, 0.065
    x1, y1 = hw + rev, hh + rev                      # 洞口外沿 0.628 / 0.778
    box((cw, 2 * (y1 + cw), cd), (-(x1 + cw / 2), 0, cd / 2), p["trim"], bevel=0.004,
        name="win_casing_l")
    box((cw, 2 * (y1 + cw), cd), (x1 + cw / 2, 0, cd / 2), p["trim"], bevel=0.004,
        name="win_casing_r")
    box((2 * (x1 + cw), cw, cd), (0, y1 + cw / 2, cd / 2), p["trim"], bevel=0.004,
        name="win_casing_t")
    # 窗套正面的浅凹槽（细阴影线；不切进洞口）
    for sx in (-1.0, 1.0):
        box((0.012, 2 * y1 + 0.06, 0.010), (sx * (x1 + cw * 0.60), 0, cd + 0.001),
            p["shadow"], name="win_casing_slot")
    box((2 * x1 + 0.10, 0.012, 0.010), (0, y1 + cw * 0.60, cd + 0.001), p["shadow"],
        name="win_casing_slot_t")

    # 外二级线脚：0.028 宽 / 0.095 凸，退台一道
    e2 = 0.028
    x2, y2 = x1 + cw, y1 + cw                        # 0.728 / 0.878
    box((e2, 2 * (y2 + e2), 0.095), (-x2 - e2 / 2, 0, 0.0475), p["trim_dark"], bevel=0.003,
        name="win_bead_l")
    box((e2, 2 * (y2 + e2), 0.095), (x2 + e2 / 2, 0, 0.0475), p["trim_dark"], bevel=0.003,
        name="win_bead_r")
    box((2 * (x2 + e2), e2, 0.095), (0, y2 + e2 / 2, 0.0475), p["trim_dark"], bevel=0.003,
        name="win_bead_t")

    # 上角隅石块 + 黄铜圆饰：把竖套与窗楣的交角压住，也给平窗套一个重点
    cq = cw + 0.02
    for sx in (-1.0, 1.0):
        qx, qy = sx * (x1 + cw / 2), y1 + cw / 2
        box((cq, cq, 0.078), (qx, qy, 0.039), p["trim"], bevel=0.005, name="win_block")
        cyl(0.027, 0.012, (qx, qy, 0.082), p["brass"], rot=rx(HALF), verts=12,
            name="win_rosette")

    # 窗楣（石）：通长挑出的石梁 + 挑檐 + 一道盖顶 + 齿饰
    yt = y2 + e2                                      # 0.906
    hwl = x2 + e2 + 0.10                              # 0.852
    box((2 * hwl, 0.062, 0.125), (0, yt + 0.031, 0.0625), p["stone"], bevel=0.004,
        name="win_lintel")
    box((2 * hwl + 0.06, 0.034, 0.155), (0, yt + 0.079, 0.0775), p["stone"], bevel=0.004,
        name="win_lintel_cap")
    box((2 * hwl + 0.02, 0.012, 0.168), (0, yt + 0.102, 0.083), p["stone"],
        name="win_hood_top")
    for i in range(13):
        dx = -0.66 + i * 0.11
        box((0.052, 0.026, 0.038), (dx, yt + 0.049, 0.129), p["stone"], name="win_dentil")
    # 拱心石：下窄上宽，压在窗楣正中，顶出挑檐一点；正面再嵌一块浅色芯石
    ky0, ky1 = y1 + cw - 0.005, yt + 0.115            # 0.873 .. 1.021
    taper_box(0.095, 0.155, ky1 - ky0, 0.135, (ky0 + ky1) / 2, 0.0, p["stone"],
              name="win_keystone")
    taper_box(0.052, 0.098, ky1 - ky0 - 0.060, 0.016, (ky0 + ky1) / 2 + 0.010, 0.135,
              p["trim"], name="win_keystone_face")

    # 窗台：加厚石台 + 圆鼻 + 滴水线 + 两只三阶托石 + 窗下裙板
    sy0 = -y2 - e2                                    # -0.906
    sw = 2 * (x2 + e2) + 0.14                         # 1.644
    box((sw, 0.060, 0.150), (0, sy0 - 0.025, 0.075), p["stone"], bevel=0.005,
        name="win_sill")
    box((sw - 0.05, 0.030, 0.192), (0, sy0 - 0.068, 0.096), p["stone"], bevel=0.005,
        name="win_sill_nose")
    box((sw - 0.22, 0.013, 0.024), (0, sy0 - 0.085, 0.010), p["shadow"],
        name="win_sill_drip")
    for sx in (-1.0, 1.0):
        bx = sx * 0.67
        box((0.085, 0.040, 0.125), (bx, sy0 - 0.072, 0.0625), p["stone"], name="win_corbel_1")
        box((0.070, 0.036, 0.088), (bx, sy0 - 0.110, 0.044), p["stone"], name="win_corbel_2")
        box((0.056, 0.032, 0.052), (bx, sy0 - 0.144, 0.026), p["stone"], name="win_corbel_3")
    apy = sy0 - 0.083
    box((1.06, 0.086, 0.062), (0, apy, 0.031), p["stone"], bevel=0.004, name="win_apron")
    box((0.86, 0.040, 0.010), (0, apy, 0.064), p["trim_dark"], name="win_apron_panel")
    box((0.72, 0.018, 0.006), (0, apy, 0.071), p["trim"], name="win_apron_bead")



# ---------------------------------------------------------------- 2 门套

def build_door_surround():
    """1.5 × 2.25 洞口：内衬、门套、门楣两级挑檐、门槛、门板、两块门芯板、执手、合页。"""
    p = palette()
    W, H = 1.5, 2.25
    hw = W / 2.0
    rev = 0.028
    box((W + 2 * rev, rev, 0.17), (0, H + rev / 2, -0.03), p["shadow"], name="door_reveal_t")
    box((rev, H, 0.17), (-hw - rev / 2, H / 2, -0.03), p["shadow"], name="door_reveal_l")
    box((rev, H, 0.17), (hw + rev / 2, H / 2, -0.03), p["shadow"], name="door_reveal_r")

    cw, cd = 0.11, 0.065
    box((cw, H, cd), (-hw - cw / 2, H / 2, cd / 2), p["trim"], bevel=0.004,
        name="door_jamb_l")
    box((cw, H, cd), (hw + cw / 2, H / 2, cd / 2), p["trim"], bevel=0.004,
        name="door_jamb_r")
    box((W + 2 * cw, 0.12, cd), (0, H + 0.06, cd / 2), p["trim"], bevel=0.004,
        name="door_head")
    # 门楣：两级挑檐 + 齿饰 + 拱心石
    box((W + 2 * cw + 0.07, 0.05, 0.10), (0, H + 0.145, 0.05), p["stone"], bevel=0.004,
        name="door_head_cap1")
    box((W + 2 * cw + 0.15, 0.038, 0.125), (0, H + 0.187, 0.0625), p["stone"],
        bevel=0.004, name="door_head_cap2")
    for i in range(9):
        box((0.055, 0.025, 0.037), (-0.64 + i * 0.16, H + 0.132, 0.0735), p["stone"],
            name="door_dentil")
    taper_box(0.11, 0.165, 0.155, 0.095, H + 0.085, 0.0, p["stone"], name="door_keystone")
    taper_box(0.060, 0.100, 0.095, 0.012, H + 0.083, 0.095, p["trim"],
              name="door_keystone_face")

    # 门槛：石材，前缘一道踏步
    box((W + 2 * cw + 0.06, 0.05, 0.21), (0, 0.025, 0.105), p["stone"], bevel=0.004,
        name="door_threshold")
    box((W + 2 * cw + 0.10, 0.025, 0.07), (0, 0.0125, 0.20), p["stone"],
        name="door_threshold_nose")

    # 门板
    dw, dh, dt = 1.40, 2.12, 0.055
    dy0 = 0.05
    box((dw, dh, dt), (0, dy0 + dh / 2, 0.02 + dt / 2), p["wood"], bevel=0.006,
        name="door_leaf")

    # 两块门芯板：外圈凸线脚（四条边对接的 rect_frame，不再叠压出黑角）+ 内圈细线
    # + 凹下去的芯板面 + 中间一块浅色凸嵌板
    for (py0, py1) in ((0.22, 1.10), (1.22, 1.98)):
        cy = dy0 + (py0 + py1) / 2
        ph = py1 - py0
        pw = 1.08
        rect_frame(pw, ph, 0.036, 0.018, 0.079, 0, cy, p["wood_trim"],
                   name="door_panel_frame")
        rect_frame(pw - 0.072, ph - 0.072, 0.012, 0.010, 0.081, 0, cy, p["wood_dark"],
                   name="door_panel_groove")
        box((pw - 0.096, ph - 0.096, 0.008), (0, cy, 0.078), p["wood"],
            name="door_panel_face")
        box((pw - 0.30, ph - 0.30, 0.006), (0, cy, 0.086), p["wood_trim"], bevel=0.004,
            name="door_panel_field")

    # 执手：底板 + 颈 + 把手 + 锁孔
    hx, hy = -0.50, 1.02
    cyl(0.045, 0.016, (hx, hy, 0.084), p["brass"], rot=rx(HALF), verts=16, name="door_rose")
    cyl(0.017, 0.05, (hx, hy, 0.106), p["brass"], rot=rx(HALF), verts=12, name="door_stem")
    box((0.14, 0.028, 0.028), (hx - 0.058, hy, 0.126), p["brass"], bevel=0.008,
        name="door_lever")
    box((0.016, 0.05, 0.008), (hx, hy - 0.105, 0.079), p["brass"], name="door_keyhole")

    # 中横档上的投信口：黄铜面板 + 盖片 + 槽口
    box((0.27, 0.042, 0.006), (0, 1.21, 0.077), p["brass"], bevel=0.003, name="door_mail_plate")
    box((0.21, 0.008, 0.004), (0, 1.20, 0.081), p["shadow"], name="door_mail_slot")
    box((0.22, 0.026, 0.006), (0, 1.228, 0.084), p["brass"], name="door_mail_flap")
    # 门牌：右上角黄铜牌
    box((0.13, 0.052, 0.006), (0.42, 2.095, 0.077), p["brass"], bevel=0.003,
        name="door_number_plate")
    box((0.085, 0.012, 0.003), (0.42, 2.095, 0.081), p["shadow"], name="door_number_inset")
    # 猫眼：上芯板中央的黄铜圈
    cyl(0.024, 0.012, (0, 1.80, 0.092), p["brass"], rot=rx(HALF), verts=12, name="door_peephole")
    cyl(0.010, 0.004, (0, 1.80, 0.097), p["shadow"], rot=rx(HALF), verts=10,
        name="door_peephole_glass")
    # 底部踢脚板（让开芯板下沿）+ 上口压条 + 两颗螺钉
    box((1.24, 0.17, 0.008), (0, 0.165, 0.0795), p["galv"], name="door_kickplate")
    box((1.24, 0.012, 0.010), (0, 0.253, 0.081), p["steel"], name="door_kick_lip")
    for kx in (-0.56, 0.56):
        for ky in (0.105, 0.225):
            cyl(0.009, 0.004, (kx, ky, 0.085), p["steel"], rot=rx(HALF), verts=8,
                name="door_kick_screw")
    # 合页：移出门板边缘并带一根竖销
    for hy2 in (0.42, 1.72):
        box((0.026, 0.11, 0.030), (0.706, hy2, 0.062), p["galv"], name="door_hinge")
        cyl(0.011, 0.135, (0.720, hy2, 0.066), p["galv"], rot=rx(HALF), verts=8,
            name="door_hinge_pin")



# ---------------------------------------------------------------- 3 店面橱窗

def build_shop_front():
    """2.4 × 2.4 店面外框：台座、壁柱、留空橱窗洞口、招牌带、齿饰檐口。

    不含玻璃、窗棂和窗扇：洞口净空 (|x| < 0.86, 0.51 < y < 1.96) 全部留给运行时的
    _window_glass。当前 WIN_W = 1.2 时 _facade_window 的 ww >= 1.5 分支不会走到，
    本件保留为可复用的店面模块（大窗宽调用时才会叠上去）。
    """
    p = palette()
    W, H = 2.4, 2.4
    hw = W / 2.0
    OX, OY0, OY1 = 0.86, 0.51, 1.96            # 留空洞口：1.72 × 1.45
    ymid = (OY0 + OY1) / 2.0

    # 台座：基脚 + 主体 + 压顶 + 三块凸板（板心再压一道深色凹槽）
    box((W, 0.07, 0.190), (0, 0.035, 0.095), p["concrete_dark"], bevel=0.004,
        name="shop_plinth_foot")
    box((W, 0.33, 0.165), (0, 0.235, 0.0825), p["concrete"], bevel=0.006,
        name="shop_plinth")
    box((W, 0.05, 0.205), (0, 0.425, 0.1025), p["stone"], bevel=0.004,
        name="shop_plinth_cap")
    for px in (-0.79, 0.0, 0.79):
        box((0.66, 0.21, 0.030), (px, 0.235, 0.180), p["concrete"], bevel=0.006,
            name="shop_plinth_panel")
        box((0.55, 0.060, 0.008), (px, 0.235, 0.156), p["concrete_dark"],
            name="shop_plinth_slot")
        box((0.68, 0.012, 0.012), (px, 0.375, 0.163), p["concrete_dark"],
            name="shop_plinth_line")

    # 洞口内衬：只压洞口外沿 0.022 的阴影线
    rev = 0.022
    box((2 * (OX + rev), rev, 0.15), (0, OY1 + rev / 2, -0.03), p["shadow"],
        name="shop_reveal_t")
    box((2 * (OX + rev), rev, 0.15), (0, OY0 - rev / 2, -0.03), p["shadow"],
        name="shop_reveal_b")
    box((rev, OY1 - OY0, 0.15), (-OX - rev / 2, ymid, -0.03), p["shadow"],
        name="shop_reveal_l")
    box((rev, OY1 - OY0, 0.15), (OX + rev / 2, ymid, -0.03), p["shadow"],
        name="shop_reveal_r")

    # 石头窗台：压住台座压顶，两头收在壁柱内沿；圆鼻 + 滴水线
    sx0 = OX + 0.075 + 0.024                   # 洞口外沿 + 框 + 外线脚 = 0.959
    box((2 * sx0, 0.060, 0.170), (0, 0.480, 0.085), p["stone"], bevel=0.005,
        name="shop_sill")
    box((2 * sx0 - 0.05, 0.030, 0.205), (0, 0.467, 0.1025), p["stone"], bevel=0.004,
        name="shop_sill_nose")
    box((2 * sx0 - 0.20, 0.012, 0.024), (0, 0.451, 0.010), p["shadow"],
        name="shop_sill_drip")

    # 洞口框线：两侧 0.075、上 0.10 宽，外凸 0.115；洞内不放任何东西
    # 竖框只到 OY1，与横楣上下相接而不在角部重叠（否则共面前脸会 z-fight 出黑块）
    box((0.075, OY1 - OY0, 0.115), (-(OX + 0.0375), (OY0 + OY1) / 2, 0.0575),
        p["trim"], bevel=0.004, name="shop_jamb_l")
    box((0.075, OY1 - OY0, 0.115), (OX + 0.0375, (OY0 + OY1) / 2, 0.0575),
        p["trim"], bevel=0.004, name="shop_jamb_r")
    box((2 * OX + 0.15, 0.10, 0.115), (0, OY1 + 0.05, 0.0575), p["trim"], bevel=0.004,
        name="shop_head")
    # 外二级线脚：0.024 宽，外凸 0.085
    e2 = 0.024
    box((e2, 2.084 - OY0, 0.085), (-(sx0 - e2 / 2), (OY0 + 2.084) / 2, 0.0425),
        p["trim_dark"], name="shop_bead_l")
    box((e2, 2.084 - OY0, 0.085), (sx0 - e2 / 2, (OY0 + 2.084) / 2, 0.0425),
        p["trim_dark"], name="shop_bead_r")
    box((2 * sx0, e2, 0.085), (0, 2.084 - e2 / 2, 0.0425), p["trim_dark"],
        name="shop_bead_t")

    # 侧壁柱：0.24 宽，带两条竖向凹槽、双层柱础与柱头
    pxp = hw - 0.125                         # 1.075；柱身 0.232、柱础 0.25 都收在 ±1.2 内
    for sx in (-1.0, 1.0):
        box((0.232, 1.535, 0.155), (sx * pxp, 1.2425, 0.0775), p["trim"], bevel=0.004,
            name="shop_pilaster")
        for gx in (-0.048, 0.048):
            box((0.020, 1.10, 0.008), (sx * pxp + gx, 1.30, 0.157), p["trim_dark"],
                name="shop_pil_groove")
        box((0.250, 0.055, 0.185), (sx * pxp, 0.505, 0.0925), p["stone"], bevel=0.003,
            name="shop_pil_base")
        box((0.250, 0.042, 0.168), (sx * pxp, 0.554, 0.084), p["stone"],
            name="shop_pil_base2")
        box((0.250, 0.045, 0.180), (sx * pxp, 1.9925, 0.090), p["stone"], bevel=0.003,
            name="shop_pil_cap1")
        box((0.250, 0.050, 0.165), (sx * pxp, 2.037, 0.0825), p["stone"],
            name="shop_pil_cap2")

    # 招牌带：深色带身 + 压条 + 凹入的铜边字牌（三块抽象铜字）
    box((W, 0.188, 0.145), (0, 2.154, 0.0725), p["trim_dark"], bevel=0.004,
        name="shop_fascia")
    box((W, 0.026, 0.175), (0, 2.261, 0.0875), p["stone"],
        name="shop_fascia_bead")
    sign_w, sign_h = 1.46, 0.115
    box((sign_w, sign_h, 0.012), (0, 2.154, 0.148), p["sign_face"], name="shop_sign_plate")
    rect_frame(sign_w + 0.04, sign_h + 0.03, 0.015, 0.018, 0.144, 0, 2.154,
               p["brass"], name="shop_sign_border")
    for (lx, lw) in ((-0.36, 0.22), (-0.06, 0.17), (0.23, 0.28)):
        box((lw, 0.048, 0.006), (lx, 2.160, 0.158), p["brass"], name="shop_sign_letter")
    box((0.76, 0.012, 0.004), (0, 2.118, 0.157), p["galv"], name="shop_sign_rule")

    # 檐口：齿饰带 + 两级挑檐，收在 2.4 高 / 0.28 出挑内
    box((W, 0.046, 0.13), (0, 2.297, 0.065), p["concrete"], name="shop_dentil_bed")
    for i in range(15):
        dx = -1.078 + i * 0.154
        box((0.062, 0.040, 0.050), (dx, 2.296, 0.155), p["stone"], name="shop_dentil")
    box((W, 0.055, 0.235), (0, 2.3425, 0.1175), p["stone"], bevel=0.004,
        name="shop_cornice")
    box((W, 0.030, 0.280), (0, 2.385, 0.140), p["stone"], bevel=0.003,
        name="shop_cornice_cap")



# ---------------------------------------------------------------- 4 腰线

def build_band_4m():
    """4.0 长 × 0.18 高 × 0.10 厚：主体 + 上挑压顶 + 下滴水 + 两道凹线 + 预制块拼缝 + 锚栓。"""
    p = palette()
    L = 4.0
    box((L, 0.13, 0.07), (0, 0.095, 0.035), p["concrete"], bevel=0.005, name="band_body")
    box((L, 0.05, 0.10), (0, 0.155, 0.05), p["concrete_dark"], bevel=0.004, name="band_cap")
    box((L, 0.03, 0.042), (0, 0.015, 0.021), p["concrete_dark"], bevel=0.003, name="band_drip")
    # 两道水平凹线（用深水泥色而不是近黑，远看不至于变成两道黑杠）
    for gy in (0.062, 0.135):
        box((L, 0.012, 0.008), (0, gy, 0.0705), p["concrete_dark"], name="band_groove")
        box((L, 0.010, 0.006), (0, gy + 0.022, 0.0705), p["stone"], name="band_shadow")
    # 压顶下沿投影线（浅挑出一道细线脚）
    box((L, 0.010, 0.010), (0, 0.124, 0.073), p["shadow"], name="band_cap_shadow")
    # 预制块拼缝：每 0.8 米一道，单条深水泥色窄缝（退在凹线之后，交叉处不共面）
    for jx in (-1.6, -0.8, 0.0, 0.8, 1.6):
        box((0.014, 0.120, 0.006), (jx, 0.103, 0.0705), p["concrete_dark"], name="band_joint")
        box((0.024, 0.016, 0.004), (jx, 0.168, 0.1002), p["shadow"], name="band_joint_cap")
    # 锚栓：每 0.4 米一颗，埋在压顶下
    for i in range(10):
        bx = -1.8 + i * 0.4
        if abs(bx) in (0.8, 1.6):
            continue
        cyl(0.014, 0.012, (bx, 0.115, 0.071), p["galv"], rot=rx(HALF), verts=8,
            name="band_bolt")


# ---------------------------------------------------------------- 5 檐口

def build_cornice_4m():
    """4.0 长 × 0.28 高 × 0.22 厚：四级退台 + 齿饰 + 三道线脚 + 端头收边 + 滴水槽。"""
    p = palette()
    L = 4.0
    box((L, 0.05, 0.10), (0, 0.025, 0.05), p["concrete"], bevel=0.004, name="cor_bed")
    box((L, 0.018, 0.115), (0, 0.009, 0.0575), p["concrete_dark"], bevel=0.002,
        name="cor_bed_fillet")
    box((L, 0.06, 0.15), (0, 0.08, 0.075), p["concrete"], bevel=0.004, name="cor_step1")
    box((L, 0.08, 0.18), (0, 0.15, 0.09), p["concrete"], bevel=0.004, name="cor_step2")
    box((L, 0.06, 0.20), (0, 0.22, 0.10), p["concrete"], bevel=0.004, name="cor_fascia")
    box((L, 0.04, 0.22), (0, 0.26, 0.11), p["concrete_dark"], bevel=0.004, name="cor_cap")
    # 齿饰：从第二级正面挑出、顶到檐板下沿（以前只凸出 2 mm，远处看不见）
    for i in range(11):
        dx = -1.8 + i * 0.36
        box((0.10, 0.050, 0.045), (dx, 0.145, 0.195), p["stone"], name="cor_dentil")
    # 檐板上三道细线脚（深灰水泥，比纯黑柔和）
    for dy in (0.20, 0.215, 0.235):
        box((L, 0.008, 0.012), (0, dy, 0.206), p["concrete_dark"], name="cor_line")
    # 檐下滴水线
    box((L - 0.08, 0.014, 0.032), (0, 0.231, 0.198), p["shadow"], name="cor_drip")
    # 两端收边
    for sx in (-1.0, 1.0):
        box((0.02, 0.28, 0.22), (sx * (L / 2 - 0.01), 0.14, 0.11), p["concrete_dark"],
            name="cor_end")



# ---------------------------------------------------------------- 6 阳台

def build_balcony():
    """1.8 × 0.5 × 1.0：楼板 + 挑边 + 两个牛腿 + 栏杆立柱、竖杆、上下扶手。"""
    p = palette()
    W, D = 1.8, 0.5
    hw = W / 2.0

    box((W, 0.12, D), (0, 0.06, D / 2), p["concrete"], bevel=0.008, name="bal_slab")
    box((W, 0.045, 0.045), (0, 0.0225, D - 0.0225), p["concrete_dark"], name="bal_nose")
    box((W - 0.06, 0.02, 0.03), (0, -0.01, D - 0.06), p["shadow"], name="bal_drip")
    # 牛腿：墙脚两个三角托（落在 y<0，安装时被墙挡住）
    for bx in (-0.66, 0.66):
        tri_prism([(-0.30, 0.0), (0.0, 0.0), (0.0, 0.34)], bx, 0.13, p["concrete"],
                  name="bal_corbel")

    rail_y0 = 0.12
    top = 1.0

    # 立柱：前沿四角 + 中间，墙侧两根
    for px in (-hw + 0.06, 0.0, hw - 0.06):
        box((0.055, top - rail_y0, 0.055), (px, (rail_y0 + top) / 2, D - 0.055),
            p["steel"], name="bal_post")
    for px in (-hw + 0.06, hw - 0.06):
        box((0.055, top - rail_y0, 0.055), (px, (rail_y0 + top) / 2, 0.055),
            p["steel"], name="bal_post_wall")

    # 竖杆：前沿 11 根，两侧各 3 根
    for i in range(11):
        px = -hw + 0.16 + i * (W - 0.32) / 10.0
        box((0.022, top - rail_y0 - 0.12, 0.022), (px, (rail_y0 + top) / 2, D - 0.055),
            p["steel"], name="bal_baluster")
    for sz in (0.14, 0.26, 0.38):
        for sx in (-1.0, 1.0):
            box((0.022, top - rail_y0 - 0.12, 0.022),
                (sx * (hw - 0.055), (rail_y0 + top) / 2, sz), p["steel"],
                name="bal_baluster_side")

    # 扶手：顶扶手 + 下横档（前沿与两侧连成 U 形）
    box((W, 0.045, 0.075), (0, top - 0.0225, D - 0.055), p["steel"], name="bal_toprail")
    box((W, 0.03, 0.045), (0, rail_y0 + 0.34, D - 0.055), p["steel"], name="bal_midrail")
    for sx in (-1.0, 1.0):
        box((0.075, 0.045, D - 0.02), (sx * (hw - 0.055), top - 0.0225, (D - 0.02) / 2),
            p["steel"], name="bal_toprail_side")
        box((0.045, 0.03, D - 0.02), (sx * (hw - 0.055), rail_y0 + 0.34, (D - 0.02) / 2),
            p["steel"], name="bal_midrail_side")


# ---------------------------------------------------------------- 7 空调外机

def build_ac_unit():
    """窗式空调 0.72 × 0.55 × 0.38：机壳、面板、出风/进风格栅、托架、冷凝水管。"""
    p = palette()
    # 机壳 0.72 × 0.50 × 0.345，下面 0.05 装托架，整体正好 0.72 × 0.55 × 0.38
    W, H, D = 0.72, 0.50, 0.345
    CY = 0.025
    hw, hh = W / 2.0, H / 2.0

    box((W, H, D), (0, CY, D / 2), p["plastic"], bevel=0.012, name="ac_body")
    box((W - 0.03, H - 0.03, 0.02), (0, CY, D + 0.01), p["plastic_dark"], name="ac_face")

    # 上部出风格栅：横向 6 片
    for i in range(6):
        box((W - 0.10, 0.017, 0.012), (0, CY + 0.17 - i * 0.05, D + 0.026), p["plastic"],
            name="ac_louver")
    # 中部竖格栅
    for i in range(6):
        box((0.018, 0.17, 0.012), (-0.26 + i * 0.104, CY - 0.15, D + 0.026), p["plastic_dark"],
            name="ac_grille")
    # 底部水盘与排水口
    box((W - 0.06, 0.035, 0.03), (0, CY - hh + 0.0175, D + 0.012), p["plastic_dark"],
        name="ac_drain_pan")
    cyl(0.014, 0.047, (0.22, CY - hh - 0.0235, 0.05), p["rubber"], verts=10, name="ac_drain")

    # 支架：两根角钢托臂 + 墙板 + 斜撑，占满机壳下方 0.05
    for sx in (-1.0, 1.0):
        bx = sx * 0.26
        box((0.045, 0.05, D), (bx, CY - hh - 0.025, D / 2), p["rust"], name="ac_bracket_arm")
        box((0.05, 0.22, 0.022), (bx, CY - hh + 0.06, 0.011), p["rust"], name="ac_bracket_plate")
        strut((bx, CY - hh - 0.038, 0.03), (bx, CY - hh + 0.02, D - 0.03), 0.011,
              p["rust"], verts=8, name="ac_brace")
    box((0.34, 0.018, 0.18), (0, CY + hh - 0.009, 0.16), p["plastic_dark"], name="ac_top_vent")


# ---------------------------------------------------------------- 8 招牌

def build_signboard():
    """1.6 × 0.42：底板、面板、边框、两条安装脚、四颗螺栓、三块字块。"""
    p = palette()
    W, H = 1.6, 0.42
    hw = W / 2.0

    box((W, H, 0.045), (0, H / 2, 0.062), p["steel"], bevel=0.004, name="sign_back")
    box((W - 0.02, H - 0.02, 0.022), (0, H / 2, 0.034), p["sign_face"], bevel=0.003,
        name="sign_face")
    # 边框：四周 0.035 宽、凸 0.02
    rect_frame(W, H, 0.035, 0.055, 0.082, 0, H / 2, p["galv"], name="sign_frame")
    # 面板上的字块：三块高低不同的浮雕，远看像一串字
    for (lx, lw, lh, ly) in ((-0.46, 0.34, 0.055, H / 2 + 0.03),
                             (-0.06, 0.26, 0.055, H / 2 + 0.03),
                             (0.30, 0.38, 0.045, H / 2 - 0.05)):
        box((lw, lh, 0.008), (lx, ly, 0.089), p["brass"], name="sign_letter")
    box((0.86, 0.022, 0.006), (0, H / 2 - 0.095, 0.089), p["trim_dark"], name="sign_rule")
    # 两条安装脚：从板背伸到墙面
    for sx in (-1.0, 1.0):
        box((0.06, 0.30, 0.045), (sx * 0.55, H / 2, 0.0225), p["steel"], name="sign_foot")
        box((0.10, 0.06, 0.045), (sx * 0.55, H / 2, 0.0225), p["steel"], name="sign_foot_pad")
    # 螺栓
    for sx in (-1.0, 1.0):
        for sy in (0.055, H - 0.055):
            cyl(0.012, 0.01, (sx * (hw - 0.035), sy, 0.139), p["galv"], rot=rx(HALF),
                verts=8, name="sign_bolt")


# ---------------------------------------------------------------- 9 遮阳篷

def build_awning():
    """2.2 宽 × 0.9 出挑：斜布面、前垂布（竖向折痕）、两侧三角片、墙侧固定梁、两根斜拉撑。"""
    p = palette()
    W, OUT, DROP = 2.2, 0.9, 0.45
    slope = math.hypot(OUT, DROP)
    ang = math.atan2(DROP, OUT)

    # 斜布面：靠墙 (y=0, z=0)、外沿 (y=-0.45, z=0.9)
    box((W, 0.028, slope), (0, -DROP / 2, OUT / 2 - 0.009), p["canvas"], rot=rx(ang),
        name="aw_canvas")
    # 前垂布 + 下摆包边
    box((W, 0.19, 0.024), (0, -DROP - 0.092, OUT - 0.012), p["canvas_dark"], name="aw_valance")
    box((W, 0.026, 0.030), (0, -DROP - 0.196, OUT - 0.015), p["canvas"], name="aw_hem")
    # 布面上的分色条
    for i in range(2):
        box((0.05, 0.004, slope - 0.06), (-0.55 + i * 1.1, -DROP / 2, OUT / 2 - 0.009),
            p["canvas_dark"], rot=rx(ang), name="aw_stripe")
    # 垂布的竖向折痕：9 道
    for i in range(9):
        px = -W / 2 + 0.13 + i * (W - 0.26) / 8.0
        box((0.026, 0.185, 0.010), (px, -DROP - 0.092, OUT - 0.007), p["canvas_dark"],
            name="aw_pleat")
    # 两侧三角片
    for sx in (-1.0, 1.0):
        tri_prism([(0.0, 0.0), (0.0, OUT), (-DROP, OUT)], sx * (W / 2 - 0.014), 0.026,
                  p["canvas_dark"], name="aw_side")
        box((0.026, 0.03, OUT), (sx * (W / 2 - 0.014), -0.015, OUT / 2), p["canvas_dark"],
            name="aw_side_hem")
    # 墙侧固定梁
    box((W, 0.09, 0.055), (0, 0.01, 0.0275), p["steel"], name="aw_wall_rail")
    for sx in (-1.0, 1.0):
        box((0.09, 0.07, 0.07), (sx * (W / 2 - 0.05), 0.0, 0.02), p["steel"],
            name="aw_wall_bracket")
    # 两根斜拉撑：墙下沿到外沿
    for sx in (-1.0, 1.0):
        strut((sx * (W / 2 - 0.10), -0.62, 0.02), (sx * (W / 2 - 0.10), -DROP + 0.01, OUT - 0.03),
              0.012, p["steel"], verts=8, name="aw_stay")
    # 布面上的四只固定扣
    for sx in (-0.9, 0.0, 0.9):
        cyl(0.017, 0.006, (sx, -0.06, 0.12), p["brass"], rot=rx(ang), verts=8,
            name="aw_grommet")


# ---------------------------------------------------------------- 10 消防梯

def build_fire_escape():
    """1.2 × 3.0：两层平台（1.05 / 2.10，格栅面）、栏杆、托梁/墙托架、层间踏步与斜梁、竖梯。"""
    p = palette()
    W, D = 1.2, 0.72
    hw = W / 2.0
    levels = (1.05, 2.10)
    deck_t = 0.05
    rail_h = 0.90
    deck_w = W - 0.10
    for ly in levels:
        # 平台：中间板 + 两侧槽钢边梁（对接，不再叠压共面）+ 格栅条
        box((deck_w, deck_t, D), (0, ly - deck_t / 2, D / 2), p["steel"], name="fe_deck")
        for i in range(8):
            box((deck_w - 0.06, 0.028, 0.045), (0, ly + 0.013, 0.06 + i * 0.085),
                p["galv"], name="fe_grate")
        for sx in (-1.0, 1.0):
            box((0.05, 0.085, D), (sx * (hw - 0.025), ly - 0.020, D / 2), p["steel"],
                name="fe_edge")
            box((0.028, 0.045, D - 0.04), (sx * (hw - 0.014), ly - 0.087, D / 2 + 0.02),
                p["steel"], name="fe_edge_under")
        # 平台底：两根横托梁 + 墙边三角托架 + 挂耳螺栓
        for bz in (0.18, 0.54):
            box((deck_w, 0.06, 0.05), (0, ly - 0.08, bz), p["steel"], name="fe_joist")
        for sx in (-1.0, 1.0):
            tri_prism([(ly - 0.44, 0.0), (ly - 0.11, 0.0), (ly - 0.11, 0.38)],
                      sx * 0.46, 0.045, p["steel"], name="fe_wall_brace")
        for tx in (-0.42, 0.42):
            box((0.10, 0.14, 0.05), (tx, ly - 0.06, 0.025), p["steel"], name="fe_wall_tab")
            cyl(0.013, 0.012, (tx, ly - 0.11, 0.052), p["galv"], rot=rx(HALF), verts=8,
                name="fe_tab_bolt")

        # 栏杆：立柱 + 上/中/下横杆
        top = ly + rail_h
        for (px, pz) in ((-hw + 0.04, 0.04), (hw - 0.04, 0.04),
                         (-hw + 0.04, D - 0.04), (hw - 0.04, D - 0.04),
                         (0.0, D - 0.04)):
            box((0.04, rail_h, 0.04), (px, (ly + top) / 2, pz), p["steel"],
                name="fe_post")
            box((0.055, 0.012, 0.055), (px, top - 0.006, pz), p["steel"], name="fe_post_cap")
        box((W, 0.045, 0.045), (0, top - 0.0225, D - 0.04), p["steel"], name="fe_rail_top")
        box((W, 0.035, 0.035), (0, ly + 0.47, D - 0.04), p["steel"], name="fe_rail_mid")
        box((W, 0.030, 0.030), (0, ly + 0.20, D - 0.04), p["steel"], name="fe_rail_low")
        for sx in (-1.0, 1.0):
            box((0.045, 0.045, D - 0.02), (sx * (hw - 0.04), top - 0.0225, (D - 0.02) / 2),
                p["steel"], name="fe_rail_top_side")
            box((0.035, 0.035, D - 0.02), (sx * (hw - 0.04), ly + 0.47, (D - 0.02) / 2),
                p["steel"], name="fe_rail_mid_side")
            box((0.030, 0.030, D - 0.02), (sx * (hw - 0.04), ly + 0.20, (D - 0.02) / 2),
                p["steel"], name="fe_rail_low_side")

    # 层间踏步：从下层平台沿 +X 升到上层，7 级
    y0, y1 = levels[0] + 0.02, levels[1]
    n = 7
    rise = (y1 - y0) / n
    run = 0.145
    for i in range(n):
        box((0.185, 0.03, 0.56), (-0.50 + (i + 0.5) * run, y0 + (i + 0.5) * rise,
                                  D / 2 + 0.03), p["galv"], name="fe_step")
    # 斜梁：两道
    ang = math.atan2(y1 - y0, run * n)
    ln = math.hypot(run * n, y1 - y0)
    for sz in (0.10, D - 0.02):
        box((ln, 0.05, 0.032), (0.0, (y0 + y1) / 2, sz), p["steel"], rot=rz(ang),
            name="fe_stringer")
    # 踏步两侧扶手（外侧 + 内侧）+ 3 根扶手小立杆
    strut((-0.50, y0 + 0.78, D - 0.02), (0.48, y0 + 1.55, D - 0.02), 0.019, p["steel"],
          verts=8, name="fe_stair_rail")
    strut((-0.50, y0 + 0.78, 0.10), (0.48, y0 + 1.55, 0.10), 0.019, p["steel"],
          verts=8, name="fe_stair_rail_in")
    for bx in (-0.40, 0.0, 0.40):
        yr = y0 + 0.78 + (bx + 0.50) * (0.77 / 0.98)
        ys = y0 + (bx + 0.50) * (y1 - y0) / (run * n)
        strut((bx, ys, D - 0.02), (bx, yr, D - 0.02), 0.011, p["steel"], verts=6,
              name="fe_stair_baluster")

    # 竖梯：两根扁钢 + 6 根踏步，从地面通到下层平台；两道墙撑 + 2 根横撑
    for sx in (-1.0, 1.0):
        box((0.04, levels[0], 0.04), (sx * 0.21, levels[0] / 2, D + 0.05), p["rust"],
            name="fe_ladder_rail")
    for i in range(6):
        cyl(0.016, 0.42, (0, 0.20 + i * 0.16, D + 0.05), p["galv"], rot=(0.0, HALF, 0.0),
            verts=8, name="fe_rung")
    for sy in (0.70, 1.00):
        box((0.42, 0.035, 0.032), (0, sy, D + 0.02), p["rust"], name="fe_ladder_tie")
    for sx in (-1.0, 1.0):
        for sy in (0.30, 0.92):
            box((0.035, 0.035, D + 0.04), (sx * 0.21, sy, (D + 0.04) / 2), p["rust"],
                name="fe_ladder_standoff")



# ---------------------------------------------------------------- 11 雨落管

def build_downpipe():
    """0.1 直径 × 3.0 高：管身 + 接缝箍 + 两个卡箍/墙撑/螺栓、顶部雨水斗与背板、底部弯头。"""
    p = palette()
    r = 0.05
    zc = 0.065

    cyl(r, 2.82, (0, 1.43, zc), p["galv"], verts=16, name="dp_pipe")
    # 顶部雨水斗：口大底小，上沿翻边；贴墙背板 + 颈部收口
    hzc = 0.150
    box((0.22, 0.20, 0.018), (0, 2.885, 0.009), p["galv"], name="dp_hopper_back")
    cone(r + 0.004, 0.15, 0.20, (0, 2.90, hzc), p["galv"], verts=16, name="dp_hopper")
    torus(0.148, 0.008, (0, 2.992, hzc), p["galv"], name="dp_hopper_rim")
    cyl(r + 0.008, 0.030, (0, 2.795, zc), p["galv"], verts=16, name="dp_hopper_neck")
    # 管身接缝箍（两道）
    for jy in (0.50, 1.60):
        cyl(r + 0.005, 0.035, (0, jy, zc), p["galv"], verts=16, name="dp_joint")
    # 两个卡箍 + 墙撑 + 两侧螺栓
    for cy in (0.85, 2.35):
        cyl(r + 0.018, 0.075, (0, cy, zc), p["steel"], verts=16, name="dp_clamp")
        box((0.09, 0.055, 0.05), (0, cy, 0.025), p["steel"], name="dp_bracket")
        for bx in (-0.036, 0.036):
            cyl(0.008, 0.010, (bx, cy, zc + r + 0.019), p["galv"], rot=rx(HALF), verts=8,
                name="dp_clamp_bolt")
    # 顶部吊箍：雨水斗下方再拉一道墙撑
    box((0.12, 0.045, 0.050), (0, 2.70, 0.025), p["galv"], name="dp_top_bracket")
    # 底部弯头：向下折出，贴墙
    cyl(r, 0.16, (0, 0.13, zc + 0.01), p["galv"], verts=16, name="dp_collar")
    strut((0, 0.10, zc), (0, 0.05, zc + 0.12), r, p["galv"], verts=16, name="dp_elbow")





# ---------------------------------------------------------------- 12 屋顶水箱

def build_roof_tank():
    """1.2 × 1.0 × 1.4：四腿支架 + 交叉撑、桶身、两道箍、锥顶、检修口、出水管与阀轮。"""
    p = palette()
    BH = 0.26
    BODY_H = 0.94
    R = 0.48
    top = BH + BODY_H

    # 支架：四腿 + 上下横撑 + 脚板 + 顶圈
    for sx in (-1.0, 1.0):
        for sz in (-1.0, 1.0):
            lx, lz = sx * 0.45, sz * 0.34
            box((0.065, BH, 0.065), (lx, BH / 2, lz), p["steel"], name="rt_leg")
            box((0.11, 0.02, 0.11), (lx, 0.01, lz), p["steel"], name="rt_foot")
    for sy in (0.06, 0.21):
        for sz in (-1.0, 1.0):
            box((0.98, 0.032, 0.032), (0, sy, sz * 0.34), p["steel"], name="rt_brace_x")
        for sx in (-1.0, 1.0):
            box((0.032, 0.032, 0.76), (sx * 0.45, sy, 0), p["steel"], name="rt_brace_z")
    box((1.06, 0.04, 0.82), (0, BH - 0.02, 0), p["steel"], name="rt_ring")

    # 桶身 + 两道箍
    cyl(R, BODY_H, (0, BH + BODY_H / 2, 0), p["tank"], verts=22, name="rt_body")
    for by in (BH + 0.24, BH + 0.68):
        torus(R + 0.006, 0.012, (0, by, 0), p["tank_band"], name="rt_band")
    # 锥顶 + 检修口（顶在 1.40）
    cone(R, 0.05, 0.14, (0, top + 0.07, 0), p["tank_band"], verts=22, name="rt_roof")
    cyl(0.075, 0.07, (0, top + 0.165, 0), p["galv"], verts=14, name="rt_hatch")
    torus(0.078, 0.008, (0, top + 0.192, 0), p["galv"], name="rt_hatch_rim")
    # 出水管 + 阀轮（收在 1.2 宽以内）
    cyl(0.030, 0.11, (0.525, BH + 0.12, 0), p["galv"], rot=(0.0, HALF, 0.0), verts=12,
        name="rt_outlet")
    cyl(0.045, 0.06, (0.555, BH + 0.12, 0), p["steel"], rot=(0.0, HALF, 0.0), verts=12,
        name="rt_valve_body")
    torus(0.052, 0.011, (0.560, BH + 0.12, 0), p["rust"], rot=(0.0, HALF, 0.0),
          name="rt_valve_wheel")
    # 溢流管：贴着桶身外侧（原先在 (-0.42, ..., -0.45) 离桶外壁 0.14 悬空），
    # 上下各接一截水平短管回桶身。
    ox = -(R + 0.03)
    cyl(0.024, 0.62, (ox, BH + 0.55, 0), p["galv"], verts=10, name="rt_overflow")
    for oy in (BH + 0.24, BH + 0.86):
        cyl(0.024, 0.100, (ox + 0.05, oy, 0), p["galv"], rot=(0.0, HALF, 0.0), verts=10,
            name="rt_overflow_elbow")
    # 侧面爬梯：两根竖轨 + 4 根横档 + 3 组靠桶支脚（原先四根横档单独浮在桶边）
    for rz in (-1.0, 1.0):
        box((0.030, 0.82, 0.030), (R + 0.03, BH + 0.55, rz * 0.135), p["galv"],
            name="rt_ladder_rail")
    for i in range(4):
        box((0.026, 0.026, 0.270), (R + 0.03, BH + 0.20 + i * 0.20, 0), p["galv"],
            name="rt_rung")
    for sy in (BH + 0.18, BH + 0.56, BH + 0.94):
        for rz in (-1.0, 1.0):
            box((0.085, 0.035, 0.035), (R - 0.012, sy, rz * 0.135), p["steel"],
                name="rt_ladder_standoff")


# ---------------------------------------------------------------- 13/14 外墙板

def build_wall_panel(total_w):
    """4.0 / 8.0 × 3.0 × 0.12：背板、分块面板、竖向缝收边条、顶部压条、四角螺栓。"""
    p = palette()
    H = 3.0
    hw = total_w / 2.0
    n = 2 if total_w < 6.0 else 4
    gap = 0.05
    pw = (total_w - gap * (n - 1)) / n

    box((total_w, H, 0.04), (0, H / 2, 0.02), p["shadow"], name="wp_back")
    for i in range(n):
        cx = -hw + pw / 2 + i * (pw + gap)
        box((pw, H - 0.12, 0.076), (cx, H / 2, 0.078), p["concrete"], bevel=0.005,
            name="wp_panel")
        # 面板上一道浅竖槽，避免整块平得像布景
        box((0.018, H - 0.5, 0.004), (cx, H / 2, 0.116), p["concrete_dark"], name="wp_score")
        # 四角螺栓（螺栓头平齐板面）
        for bx in (-1.0, 1.0):
            for by in (0.28, H - 0.28):
                cyl(0.013, 0.008, (cx + bx * (pw / 2 - 0.10), by, 0.116), p["galv"],
                    rot=rx(HALF), verts=8, name="wp_bolt")
    # 竖向缝：缝里压一条收边条（比板面略退）
    for i in range(n - 1):
        jx = -hw + pw * (i + 1) + gap * (i + 0.5)
        box((0.032, H - 0.12, 0.028), (jx, H / 2, 0.054), p["galv"], name="wp_joint")
    # 顶部压条 + 底部收边（厚度都收在 0.12 以内）
    box((total_w, 0.08, 0.12), (0, H - 0.04, 0.06), p["galv"], name="wp_top_strip")
    box((total_w, 0.05, 0.05), (0, 0.025, 0.025), p["concrete_dark"], name="wp_bottom_strip")


# ---------------------------------------------------------------- 导出

def join_by_material():
    """把同材质的网格合成一个对象：GLB 里几十上百个 MeshInstance 会拖垮 draw call。"""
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
    n = 0
    for o in bpy.data.objects:
        if o.type != "MESH":
            continue
        for poly in o.data.polygons:
            n += max(0, len(poly.vertices) - 2)
    return n


def export(name, tris):
    join_by_material()
    path = os.path.join(OUT, name + ".glb")
    bpy.ops.export_scene.gltf(filepath=path, export_format="GLB", export_apply=True)
    kb = os.path.getsize(path) / 1024.0
    print("BLENDER: %-16s %7.1f KB   tris=%d" % (name, kb, tris))
    return kb


BUILDERS = [
    ("window_surround", build_window_surround),
    ("door_surround", build_door_surround),
    ("shop_front", build_shop_front),
    ("band_4m", build_band_4m),
    ("cornice_4m", build_cornice_4m),
    ("balcony", build_balcony),
    ("ac_unit", build_ac_unit),
    ("signboard", build_signboard),
    ("awning", build_awning),
    ("fire_escape", build_fire_escape),
    ("downpipe", build_downpipe),
    ("roof_tank", build_roof_tank),
    ("wall_panel_4x3", lambda: build_wall_panel(4.0)),
    ("wall_panel_8x3", lambda: build_wall_panel(8.0)),
]


def main():
    os.makedirs(OUT, exist_ok=True)
    rows = []
    for name, fn in BUILDERS:
        reset()
        fn()
        tris = count_tris()
        rows.append((name, export(name, tris), tris))

    print("")
    print("=== FACADE KIT ===")
    for name, kb, tris in rows:
        print("BLENDER: %-16s %7.1f KB" % (name, kb))
    worst = max(rows, key=lambda r: r[2])
    print("MAX TRIS: %d  (%s)" % (worst[2], worst[0]))
    print("TOTAL: %d files, %.1f KB" % (len(rows), sum(r[1] for r in rows)))


if __name__ == "__main__":
    main()
