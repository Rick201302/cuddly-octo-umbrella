"""折面遮脸头部原型（Blender 5.3）。

2026-12-21 用户反馈：人物面部要「折面的」，只遮脸部；部分角色保留防毒面具原本的护目镜。
本脚本不改 mcode-charart 认领中的正式兵体与 gen_soldier_glb.py，只复用其建模/蒙皮辅助函数，
把三套折面头原型导出到 tools/blender/facet_variants/：
  facet_a  普通兵/玩家：折面分体多边形护目镜 + 折面半脸呼吸面甲 + 八角滤罐
  facet_b  重装：保留原全面罩的护目镜与镜框（不删），下半脸换折面重装甲 + 八角大滤罐
  facet_c  侦察：折面单片角形风镜 + 折面布质面巾/折痕
所有新几何面均为平直着色（use_smooth=False），硬切面、不包耳、只到脸颊轮廓。

用法：
  blender.exe --background --python tools/blender/gen_facet_head.py -- \
      --out D:/deepseek/AI_NAS/TacticalStrike/tools/blender/facet_variants
"""
import argparse
import os
import sys

import bmesh
import bpy
from mathutils import Vector

SCRIPT_DIR = os.path.dirname(os.path.abspath(__file__))
TOOLS_DIR = os.path.dirname(SCRIPT_DIR)
sys.path.insert(0, TOOLS_DIR)
import gen_soldier_glb as G  # noqa: E402

FACET_STYLES = ("facet_a", "facet_b", "facet_c")

# 五列折面壳（半宽 w；边缘 / 颧骨 / 中央鼻梁前脊 的 y 深度），只覆盖正脸。
MASK_ROWS_A = [
    (1.498, 0.032, -0.082, -0.103, -0.121),
    (1.520, 0.050, -0.086, -0.112, -0.134),
    (1.546, 0.068, -0.090, -0.117, -0.141),
    (1.574, 0.078, -0.091, -0.112, -0.134),
    (1.600, 0.082, -0.090, -0.107, -0.126),
    (1.618, 0.080, -0.089, -0.104, -0.118),
]
MASK_ROWS_B = [
    (1.492, 0.040, -0.080, -0.105, -0.122),
    (1.516, 0.062, -0.088, -0.118, -0.142),
    (1.546, 0.082, -0.092, -0.124, -0.150),
    (1.574, 0.090, -0.093, -0.120, -0.142),
    (1.602, 0.092, -0.092, -0.112, -0.130),
]


def _pydata(name, verts, faces, mat, tint=None):
    mesh = bpy.data.meshes.new(name)
    mesh.from_pydata([tuple(v) for v in verts], [], faces)
    mesh.update(calc_edges=True)
    bm = bmesh.new()
    bm.from_mesh(mesh)
    bmesh.ops.triangulate(bm, faces=[f for f in bm.faces if len(f.verts) > 4])
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    # 闭壳用有符号体积确认法线朝外；否则单侧镜像件会在引擎背面剔除下消失。
    vol = 0.0
    for f in bm.faces:
        vol += f.verts[0].co.dot(f.verts[1].co.cross(f.verts[2].co))
    if vol < 0.0:
        bmesh.ops.reverse_faces(bm, faces=bm.faces[:])
    bm.to_mesh(mesh)
    bm.free()
    for p in mesh.polygons:
        p.use_smooth = False
    mesh.update()
    obj = bpy.data.objects.new(name, mesh)
    bpy.context.collection.objects.link(obj)
    obj.data.materials.append(mat)
    if tint is not None:
        G._ensure_tint_layer(obj, tint)
    return obj


def _flat(obj, tint=None):
    for p in obj.data.polygons:
        p.use_smooth = False
    if tint is not None:
        G._ensure_tint_layer(obj, tint)
    return obj


def _flat_tube(name, pts, radius, mat, sides=8, tint=None, end_radius=None):
    obj = G.create_tube(name, pts, radius, mat, sides=sides, end_radius=end_radius)
    return _flat(obj, tint)


def _flat_box(name, center, size, mat, rot_deg=(0.0, 0.0, 0.0), bevel=0.0012, tint=None):
    obj = G.create_bevel_box(name, center, size, mat, bevel, 1, rot_deg)
    return _flat(obj, tint)


def _beam(name, p0, p1, width, depth, mat, tint=None):
    """两点之间的方形截面硬棱条（平直着色），用于镜框、面甲脊线、绑带。"""
    a = Vector(p0)
    b = Vector(p1)
    d = b - a
    if d.length < 1e-6:
        raise ValueError("zero-length beam: %s" % name)
    d.normalize()
    u = d.cross(Vector((0.0, 1.0, 0.0)))
    if u.length < 1e-5:
        u = d.cross(Vector((1.0, 0.0, 0.0)))
    u.normalize()
    n = u.cross(d).normalized()
    hw = width * 0.5
    hd = depth * 0.5
    verts = []
    for p in (a, b):
        for su, sn in ((-1.0, -1.0), (1.0, -1.0), (1.0, 1.0), (-1.0, 1.0)):
            verts.append(p + u * (su * hw) + n * (sn * hd))
    faces = [(0, 1, 5, 4), (1, 2, 6, 5), (2, 3, 7, 6), (3, 0, 4, 7), (0, 3, 2, 1), (4, 5, 6, 7)]
    return _pydata(name, verts, faces, mat, tint)


def _panel_xz(name, pts_xz, y_fn, thickness, mat, tint=None):
    """XZ 多边形镜片沿 +Y 拉出厚度，构成封闭硬切面体。"""
    n = len(pts_xz)
    fv = [(x, y_fn(x), z) for (x, z) in pts_xz]
    bv = [(x, y_fn(x) + thickness, z) for (x, z) in pts_xz]
    verts = fv + bv
    faces = [list(range(n)), list(range(2 * n - 1, n - 1, -1))]
    for i in range(n):
        j = (i + 1) % n
        faces.append((i, j, n + j, n + i))
    return _pydata(name, verts, faces, mat, tint)


def _mirror(pts):
    return [(-x, z) for (x, z) in reversed(pts)]


def _shell_rows(name, rows, top_lift, thickness, mat, tint):
    """五列折面壳：前脸每格拆成两个三角切面（硬折角），背面偏移封闭成实体。"""
    nrow = len(rows)
    cols = 5
    fv = []
    bv = []
    for ri, (z, w, ye, yc, yp) in enumerate(rows):
        xs = [-w, -0.55 * w, 0.0, 0.55 * w, w]
        ys = [ye, yc, yp, yc, ye]
        for ci in range(cols):
            dz = 0.0
            if ri == nrow - 1 and top_lift:
                dz = top_lift * (0.0, 0.35, 1.0, 0.35, 0.0)[ci]
            fv.append((xs[ci], ys[ci], z + dz))
            bv.append((xs[ci], ys[ci] + thickness, z + dz))
    verts = fv + bv
    n = len(fv)

    def fi(r, c):
        return r * cols + c

    def bi(r, c):
        return n + r * cols + c

    faces = []
    for r in range(nrow - 1):
        for c in range(cols - 1):
            a, b, d, e = fi(r, c), fi(r, c + 1), fi(r + 1, c), fi(r + 1, c + 1)
            faces.append((a, b, e))
            faces.append((a, e, d))
            a, b, d, e = bi(r, c), bi(r, c + 1), bi(r + 1, c), bi(r + 1, c + 1)
            faces.append((a, e, b))
            faces.append((a, d, e))
    loop = ([(0, c) for c in range(cols)]
            + [(r, cols - 1) for r in range(1, nrow)]
            + [(nrow - 1, c) for c in range(cols - 2, -1, -1)]
            + [(r, 0) for r in range(nrow - 2, 0, -1)])
    for i in range(len(loop)):
        r0, c0 = loop[i]
        r1, c1 = loop[(i + 1) % len(loop)]
        a, b = fi(r0, c0), fi(r1, c1)
        c, d = bi(r1, c1), bi(r0, c0)
        faces.append((a, c, b))
        faces.append((a, d, c))
    return _pydata(name, verts, faces, mat, tint)


def _row_at(rows, z):
    for i in range(len(rows) - 1):
        if rows[i][0] <= z <= rows[i + 1][0]:
            t = (z - rows[i][0]) / (rows[i + 1][0] - rows[i][0])
            return tuple(rows[i][k] + (rows[i + 1][k] - rows[i][k]) * t for k in range(5))
    return rows[-1] if z >= rows[-1][0] else rows[0]


# ---------------------------------------------------------------- 零件

def _mask_shell(add, rows, top_lift, mat, thickness, tint, rails=True, rail_tint=(0.60, 0.60, 0.57)):
    add(_shell_rows("FacetMaskShell", rows, top_lift, thickness, mat, tint))
    if not rails:
        return
    nrow = len(rows)
    for sgn in (-1.0, 1.0):
        pts = []
        for ri, (z, w, ye, yc, yp) in enumerate(rows):
            zz = z + (top_lift * 0.0 if ri == nrow - 1 else 0.0)
            pts.append((sgn * (w + 0.001), ye - 0.003, zz))
        for k in range(len(pts) - 1):
            add(_beam("MaskCheekRail_%d_%d" % (int(sgn), k), pts[k], pts[k + 1],
                      0.011, 0.013, mat, rail_tint))


def _mask_spine(add, rows, top_lift, mat, tint):
    nrow = len(rows)
    pts = []
    for ri, (z, w, ye, yc, yp) in enumerate(rows):
        zz = z + (top_lift if ri == nrow - 1 else 0.0)
        pts.append((0.0, yp - 0.004, zz))
    for k in range(len(pts) - 1):
        add(_beam("MaskSpine_%d" % k, pts[k], pts[k + 1], 0.020, 0.012, mat, tint))


def _respirator_core(add, mat_gear, mat_metal, y_face, zc, scale=1.0):
    y = y_face - 0.002
    add(_flat_tube("MaskValveBody", [(0.0, y, zc), (0.0, y - 0.012, zc)],
                   0.025 * scale, mat_gear, sides=8, tint=(0.50, 0.50, 0.47)))
    add(_flat_tube("MaskValveRing", [(0.0, y - 0.007, zc), (0.0, y - 0.011, zc)],
                   0.029 * scale, mat_metal, sides=8, tint=(0.72, 0.72, 0.70)))
    add(_flat_tube("MaskValvePlate", [(0.0, y - 0.011, zc), (0.0, y - 0.017, zc)],
                   0.021 * scale, mat_metal, sides=8, tint=(0.46, 0.46, 0.44)))
    for i, dz in enumerate((-0.010, 0.0, 0.010)):
        add(_flat_box("MaskVent_%d" % i, (0.0, y - 0.019, zc + dz * scale),
                      (0.032 * scale, 0.005, 0.0045), mat_gear, (0.0, 0.0, 0.0), 0.0007, (0.22, 0.22, 0.22)))


def _filter_pod(add, tag, sgn, x, z, base_y, direction, radius, length, mat_gear, mat_metal, sides=8):
    base = Vector((sgn * x, base_y, z))
    d = Vector(direction).normalized()
    tip = base + d * length
    add(_flat_tube("MaskFilterBody_%s" % tag, [tuple(base - d * 0.006), tuple(tip)],
                   radius, mat_gear, sides=sides, tint=(0.50, 0.50, 0.47)))
    add(_flat_tube("MaskFilterRing_%s" % tag, [tuple(tip - d * 0.007), tuple(tip + d * 0.001)],
                   radius * 1.09, mat_metal, sides=sides, tint=(0.72, 0.72, 0.70)))
    add(_flat_tube("MaskFilterCap_%s" % tag, [tuple(tip - d * 0.001), tuple(tip + d * 0.004)],
                   radius * 0.68, mat_metal, sides=sides, tint=(0.56, 0.56, 0.54)))


def _goggles_split_facet(add, mat_goggle, mat_gear):
    """折面分体护目镜：左右各两片平直切面（内片朝前、外片向后折），只到眼外侧。"""
    def y_split(x):
        ax = abs(x)
        if ax <= 0.042:
            return -0.120 + max(0.0, ax - 0.008) * (0.012 / 0.034)
        return -0.108 + min(ax - 0.042, 0.038) * (0.014 / 0.038)

    for sgn in (-1.0, 1.0):
        inner = [(sgn * 0.008, 1.630), (sgn * 0.010, 1.642), (sgn * 0.042, 1.650),
                 (sgn * 0.042, 1.612), (sgn * 0.012, 1.618)]
        outer = [(sgn * 0.042, 1.650), (sgn * 0.076, 1.646), (sgn * 0.080, 1.632),
                 (sgn * 0.070, 1.616), (sgn * 0.042, 1.612)]
        # inner/outer 已按 sgn 生成到两侧，不能再 _mirror，否则负侧会翻回正侧重叠。
        lens_in = _panel_xz("FacetLensIn_%d" % int(sgn), inner, y_split, 0.006, mat_goggle, (1.0, 1.0, 1.0))
        G._tint_gradient(lens_in, 1.612, 1.650, (0.34, 0.44, 0.56), (0.92, 0.96, 1.0))
        add(lens_in)
        lens_out = _panel_xz("FacetLensOut_%d" % int(sgn), outer, y_split, 0.006, mat_goggle, (1.0, 1.0, 1.0))
        G._tint_gradient(lens_out, 1.612, 1.650, (0.28, 0.36, 0.46), (0.72, 0.78, 0.86))
        add(lens_out)
        top_px = [(sgn * 0.006, 1.647), (sgn * 0.042, 1.656), (sgn * 0.078, 1.651)]
        top_pts = [(x, y_split(x) - 0.004, z) for (x, z) in top_px]
        bot_px = [(sgn * 0.006, 1.612), (sgn * 0.042, 1.605), (sgn * 0.076, 1.611)]
        bot_pts = [(x, y_split(x) - 0.004, z) for (x, z) in bot_px]
        out_px = [(sgn * 0.080, 1.651), (sgn * 0.086, 1.632), (sgn * 0.074, 1.611)]
        out_pts = [(x, y_split(x) - 0.004, z) for (x, z) in out_px]
        in_px = [(sgn * 0.006, 1.647), (sgn * 0.003, 1.630), (sgn * 0.006, 1.612)]
        in_pts = [(x, y_split(x) - 0.004, z) for (x, z) in in_px]
        for pts, nm in ((top_pts, "GoggleTopRail"), (bot_pts, "GoggleBotRail"),
                        (out_pts, "GoggleOuterRail"), (in_pts, "GoggleInnerRail")):
            for k in range(len(pts) - 1):
                add(_beam("%s_%d_%d" % (nm, int(sgn), k), pts[k], pts[k + 1], 0.010, 0.013,
                          mat_gear, (0.38, 0.38, 0.36)))
        # 镜腿：只贴颧骨外缘收进耳罩前，不绕后脑。
        add(_beam("GoggleTempleA_%d" % int(sgn), (sgn * 0.084, y_split(0.080) - 0.005, 1.634),
                  (sgn * 0.091, -0.066, 1.630), 0.014, 0.008, mat_gear, (0.42, 0.42, 0.40)))
        add(_beam("GoggleTempleB_%d" % int(sgn), (sgn * 0.091, -0.066, 1.630),
                  (sgn * 0.089, -0.028, 1.624), 0.010, 0.006, mat_gear, (0.40, 0.40, 0.38)))
        add(_flat_box("GoggleCornerBolt_%d" % int(sgn), (sgn * 0.082, y_split(0.080) - 0.002, 1.634),
                      (0.014, 0.016, 0.024), mat_gear, (0.0, 0.0, 0.0), 0.0015, (0.34, 0.34, 0.32)))
    add(_flat_box("GoggleBridge", (0.0, -0.126, 1.633), (0.026, 0.018, 0.022),
                  mat_gear, (0.0, 0.0, 0.0), 0.003, (0.34, 0.34, 0.32)))


def _goggles_wide_facet(add, mat_goggle, mat_gear):
    """折面单片风镜：中央尖顶、鼻梁缺口，四片平直镜面折成角形。"""
    def y_wide(x):
        return -0.126 + max(0.0, abs(x)) * (0.034 / 0.084)

    outer_l = [(-0.084, 1.640), (-0.040, 1.648), (-0.062, 1.604), (-0.084, 1.618)]
    inner_l = [(-0.040, 1.648), (0.0, 1.656), (0.0, 1.622), (-0.024, 1.606), (-0.062, 1.604)]
    panels = [outer_l, inner_l, _mirror(inner_l), _mirror(outer_l)]
    for i, pts in enumerate(panels):
        lens = _panel_xz("FacetVisor_%d" % i, pts, y_wide, 0.006, mat_goggle, (1.0, 1.0, 1.0))
        shade = 0.62 + 0.10 * (1.0 if i in (1, 2) else 0.0)
        G._tint_gradient(lens, 1.606, 1.656, (0.28 * shade, 0.36 * shade, 0.46 * shade),
                         (0.96 * shade, 1.0 * shade, 1.0 * shade))
        add(lens)
    top_px = [(-0.086, 1.642), (-0.040, 1.653), (0.0, 1.661), (0.040, 1.653), (0.086, 1.642)]
    bot_px = [(-0.086, 1.618), (-0.062, 1.601), (-0.024, 1.603), (0.0, 1.620),
              (0.024, 1.603), (0.062, 1.601), (0.086, 1.618)]
    top_pts = [(x, y_wide(x) - 0.004, z) for (x, z) in top_px]
    bot_pts = [(x, y_wide(x) - 0.004, z) for (x, z) in bot_px]
    for k in range(len(top_pts) - 1):
        add(_beam("VisorTopRail_%d" % k, top_pts[k], top_pts[k + 1], 0.010, 0.013, mat_gear, (0.38, 0.38, 0.36)))
    for k in range(len(bot_pts) - 1):
        add(_beam("VisorBotRail_%d" % k, bot_pts[k], bot_pts[k + 1], 0.010, 0.013, mat_gear, (0.38, 0.38, 0.36)))
    for sgn in (-1.0, 1.0):
        add(_beam("VisorOuterRail_%d" % int(sgn), (sgn * 0.086, y_wide(0.084) - 0.004, 1.642),
                  (sgn * 0.086, y_wide(0.084) - 0.004, 1.618), 0.010, 0.013, mat_gear, (0.38, 0.38, 0.36)))
        add(_beam("VisorTempleA_%d" % int(sgn), (sgn * 0.086, y_wide(0.084) - 0.004, 1.630),
                  (sgn * 0.093, -0.064, 1.628), 0.013, 0.008, mat_gear, (0.42, 0.42, 0.40)))
        add(_beam("VisorTempleB_%d" % int(sgn), (sgn * 0.093, -0.064, 1.628),
                  (sgn * 0.090, -0.028, 1.622), 0.010, 0.006, mat_gear, (0.40, 0.40, 0.38)))


def _gaiter_details(add, rows, mat_uniform, mat_gear, mat_metal, top_lift):
    # 横向折痕（不规则的浅 V 折，比圆滑布褶更硬）
    for idx, z in enumerate((1.592, 1.572, 1.552, 1.532)):
        zz, w, ye, yc, yp = _row_at(rows, z)
        pts = [(-w * 0.58, yc - 0.003, z + 0.006),
               (-w * 0.28, yc * 0.45 + yp * 0.55 - 0.004, z + 0.002),
               (0.0, yp - 0.005, z - 0.002),
               (w * 0.28, yc * 0.45 + yp * 0.55 - 0.004, z + 0.002),
               (w * 0.58, yc - 0.003, z + 0.006)]
        for k in range(len(pts) - 1):
            add(_beam("GaiterFold_%d_%d" % (idx, k), pts[k], pts[k + 1], 0.011, 0.007,
                      mat_uniform, (0.48, 0.48, 0.44)))
    # 中央折缝
    cpts = []
    nrow = len(rows)
    for ri, (z, w, ye, yc, yp) in enumerate(rows):
        zz = z + (top_lift if ri == nrow - 1 else 0.0)
        cpts.append((0.0, yp - 0.003, zz))
    for k in range(len(cpts) - 1):
        add(_beam("GaiterCenterSeam_%d" % k, cpts[k], cpts[k + 1], 0.011, 0.007,
                  mat_uniform, (0.46, 0.46, 0.42)))
    # 右颊一个小八角排气口（侦察面巾唯一硬质件）
    zz, w, ye, yc, yp = _row_at(rows, 1.548)
    _filter_pod(add, "Scout", 1.0, 0.050, 1.548, -0.108, (0.55, -0.78, -0.30),
                0.0135, 0.011, mat_gear, mat_metal)


def _heavy_ear_armor(add, mat_gear, mat_metal):
    for sgn in (-1.0, 1.0):
        add(_flat_box("HelmetEarPlate_%d" % int(sgn), (sgn * 0.116, 0.036, 1.628),
                      (0.014, 0.074, 0.070), mat_gear, (0.0, 0.0, 0.0), 0.004, (0.74, 0.74, 0.72)))
        add(_flat_box("HelmetEarBolt_%d" % int(sgn), (sgn * 0.124, 0.036, 1.628),
                      (0.006, 0.018, 0.018), mat_metal, (0.0, 0.0, 0.0), 0.002, (0.68, 0.68, 0.68)))
    add(_flat_box("HelmetNapePad", (0.0, 0.106, 1.590), (0.120, 0.026, 0.056),
                  mat_gear, (8.0, 0.0, 0.0), 0.005, (0.70, 0.70, 0.68)))


def _heavy_keep_original_visor(add, mat_goggle, mat_gear):
    """原样保留旧全面罩（gen_soldier_glb.build_mask_full）的护目镜与上下/侧边框，不删不改。"""
    zc, RX, RY, thmax = 1.640, 0.088, 0.103, 1.02
    hh = lambda th: 0.0400 - 0.0120 * (abs(th) / thmax) ** 2
    visor = G.lens_patch("MaskVisor", -thmax, thmax, zc, hh, RX, RY, mat_goggle,
                         nx=19, nz=6, bulge=0.006, y0=G.MOY)
    G._tint_gradient(visor, zc - 0.040, zc + 0.040, (0.22, 0.32, 0.42), (0.78, 0.86, 0.92))
    add(visor)
    top_pts = [G.surf_pt(th, 1.0, zc, hh, RX, RY, bulge=0.006, push=0.003, y0=G.MOY)
               for th in [-thmax + 2.0 * thmax * i / 18.0 for i in range(19)]]
    bot_pts = [G.surf_pt(th, 0.0, zc, hh, RX, RY, bulge=0.006, push=0.003, y0=G.MOY)
               for th in [-thmax + 2.0 * thmax * i / 18.0 for i in range(19)]]
    add(G.create_tube("MaskVisorTop", top_pts, 0.0066, mat_gear, sides=8), tint=(0.50, 0.50, 0.48))
    add(G.create_tube("MaskVisorBot", bot_pts, 0.0060, mat_gear, sides=8), tint=(0.50, 0.50, 0.48))
    for sgn in (-1.0, 1.0):
        side_pts = [G.surf_pt(sgn * thmax, b, zc, hh, RX, RY, bulge=0.006, push=0.003, y0=G.MOY)
                    for b in (0.0, 0.25, 0.5, 0.75, 1.0)]
        add(G.create_tube("MaskVisorSide_%d" % int(sgn), side_pts, 0.0062, mat_gear, sides=8),
            tint=(0.50, 0.50, 0.48))


_ORIG_BUILD_HEAD = G.build_head


def build_head(style, mat_gear, mat_goggle, mat_metal, mat_uniform):
    if style not in FACET_STYLES:
        return _ORIG_BUILD_HEAD(style, mat_gear, mat_goggle, mat_metal, mat_uniform)
    parts = []

    def add(obj, rule="head", tint=None):
        obj["ts_rule"] = rule
        if tint is not None:
            G._ensure_tint_layer(obj, tint)
        parts.append(obj)
        return obj

    add(G.create_loft_mesh("BalaclavaHood", G.HOOD_PROFILES, mat_uniform, subdiv=1),
        rule="neck", tint=(0.60, 0.60, 0.58))
    add(G.create_tube("BalaclavaCrownSeam",
                      [(0.0, -0.096, 1.672), (0.0, -0.087, 1.700), (0.0, -0.048, 1.731),
                       (0.0, 0.008, 1.738), (0.0, 0.058, 1.712), (0.0, 0.083, 1.668)],
                      0.0018, mat_uniform, sides=5), tint=(0.42, 0.42, 0.40))

    if style == "facet_a":
        G.build_helmet(add, mat_gear, mat_metal, cut="high", chin_strap=True, strobe=True)
        G.build_ear_pro(add, mat_gear, mat_metal, boom=True)
        _goggles_split_facet(add, mat_goggle, mat_gear)
        _mask_shell(add, MASK_ROWS_A, 0.014, mat_gear, 0.016, (0.88, 0.88, 0.84))
        _mask_spine(add, MASK_ROWS_A, 0.014, mat_gear, (0.62, 0.62, 0.59))
        _respirator_core(add, mat_gear, mat_metal, -0.140, 1.552, 1.0)
        for sgn in (-1.0, 1.0):
            _filter_pod(add, "A_%d" % int(sgn), sgn, 0.050, 1.540, -0.114,
                        (sgn * 0.58, -0.76, -0.30), 0.021, 0.019, mat_gear, mat_metal, 8)
    elif style == "facet_b":
        G.build_helmet(add, mat_gear, mat_metal, cut="full", chin_strap=False, strobe=True)
        _heavy_ear_armor(add, mat_gear, mat_metal)
        _heavy_keep_original_visor(add, mat_goggle, mat_gear)
        _mask_shell(add, MASK_ROWS_B, 0.0, mat_gear, 0.018, (0.86, 0.86, 0.82),
                    rail_tint=(0.58, 0.58, 0.55))
        _mask_spine(add, MASK_ROWS_B, 0.0, mat_gear, (0.58, 0.58, 0.55))
        _respirator_core(add, mat_gear, mat_metal, -0.150, 1.548, 1.20)
        for sgn in (-1.0, 1.0):
            _filter_pod(add, "B_%d" % int(sgn), sgn, 0.060, 1.536, -0.120,
                        (sgn * 0.68, -0.68, -0.28), 0.028, 0.024, mat_gear, mat_metal, 8)
            add(_beam("MaskHeadStrapA_%d" % int(sgn), (sgn * 0.080, -0.100, 1.602),
                      (sgn * 0.096, -0.046, 1.606), 0.014, 0.008, mat_gear, (0.42, 0.42, 0.40)))
            add(_beam("MaskHeadStrapB_%d" % int(sgn), (sgn * 0.096, -0.046, 1.606),
                      (sgn * 0.097, 0.020, 1.612), 0.012, 0.007, mat_gear, (0.42, 0.42, 0.40)))
    else:
        G.build_helmet(add, mat_gear, mat_metal, cut="high", chin_strap=True, strobe=False)
        G.build_ear_pro(add, mat_gear, mat_metal, boom=True)
        _goggles_wide_facet(add, mat_goggle, mat_gear)
        _mask_shell(add, MASK_ROWS_A, 0.008, mat_uniform, 0.015, (0.74, 0.74, 0.68), rails=False)
        _gaiter_details(add, MASK_ROWS_A, mat_uniform, mat_gear, mat_metal, 0.008)
    return parts


G.build_head = build_head


def main():
    argv = sys.argv
    argv = argv[argv.index("--") + 1:] if "--" in argv else []
    ap = argparse.ArgumentParser()
    ap.add_argument("--out", required=True)
    ap.add_argument("--styles", default="facet_a,facet_b,facet_c")
    args = ap.parse_args(argv)
    os.makedirs(args.out, exist_ok=True)
    for style in [s.strip() for s in args.styles.split(",") if s.strip()]:
        if style not in FACET_STYLES:
            raise SystemExit("unknown style: %s" % style)
        body_obj = G.build_soldier(style, "std")
        G.report_metrics(body_obj, "%s" % style)
        G.export_glb(os.path.join(args.out, "%s.glb" % style))


if __name__ == "__main__":
    main()
