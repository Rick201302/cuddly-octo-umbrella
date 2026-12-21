"""生涯第 60 章终局 Boss「终局指挥官」专属造型生成器。

写实重装路线：全遮脸黑色橡胶防毒面具（圆形平镜片 + 金属压圈 + 双滤罐 + 呼气阀 + 头带）
+ 实战高切全护头盔（圆顶、包耳、后颈护片、边缘包边与三条加强筋），
深石墨重甲：厚胸甲/腹甲/背甲/侧围、双层护肩、护喉、护臂、甲裙、护膝、胫甲、装甲靴。
无皮肤/眼睛/牙齿材质，无尖冠/角/宝石/发光件，无电台/天线/弹匣包/水袋/枪套等附件。
蒙皮到 7 骨 + 单位长度手臂/手甲供 IK 驱动。
用法： blender --background --factory-startup --python tools/blender/gen_facet_boss.py -- --out <目录>
输出： boss_body_elite.glb
"""
import argparse
import math
import os
import sys

import bpy
from mathutils import Vector

HERE = os.path.dirname(os.path.abspath(__file__))
TOOLS_DIR = os.path.dirname(HERE)
for _p in (HERE, TOOLS_DIR):
    if _p not in sys.path:
        sys.path.insert(0, _p)

import gen_soldier_glb as G  # noqa: E402
import gen_characters as C  # noqa: E402
import gen_facet_head as F  # noqa: E402


# ============================================================ 基础工具

def _flat(obj):
    for poly in obj.data.polygons:
        poly.use_smooth = False
    return obj


def _smooth(obj):
    for poly in obj.data.polygons:
        poly.use_smooth = True
    return obj


def _mat(name, color, metallic, roughness):
    return C.make_material(name, color, metallic, roughness)


def _box(name, center, size, mat, rot=(0.0, 0.0, 0.0), bevel=0.008, seg=2, smooth=False):
    obj = C.bevel_box(name, center, size, mat, bevel, seg, rot)
    return _smooth(obj) if smooth else _flat(obj)


def _loft(name, sections, mat, axis="Z", n=12, smooth=False, cap_start=True, cap_end=True):
    obj = C.loft(name, sections, mat, axis=axis, n=n, cap_start=cap_start, cap_end=cap_end)
    return _smooth(obj) if smooth else _flat(obj)


def _shift(obj, dx, dy=0.0, dz=0.0):
    for v in obj.data.vertices:
        v.co.x += dx
        v.co.y += dy
        v.co.z += dz
    return obj


def _pyd(name, verts, faces, mat, smooth=False):
    obj = F._pydata(name, verts, faces, mat)
    return _smooth(obj) if smooth else obj


def _basis(axis):
    a = Vector(axis).normalized()
    ref = Vector((0.0, 0.0, 1.0)) if abs(a.z) < 0.9 else Vector((1.0, 0.0, 0.0))
    u = a.cross(ref).normalized()
    w = a.cross(u).normalized()
    return a, u, w


def _lathe(name, center, axis, profile, mat, n=24, smooth=True, loop=False):
    """绕 axis 旋转的实体：profile 为 [(t, r), ...]，r=0 的点收成极点。"""
    c = Vector(center)
    a, u, w = _basis(axis)
    verts = []
    rings = []
    for (t, r) in profile:
        if r <= 1e-6:
            rings.append([len(verts)])
            verts.append(c + a * t)
        else:
            ring = []
            for k in range(n):
                ang = 2.0 * math.pi * k / n
                ring.append(len(verts))
                verts.append(c + a * t + u * (math.cos(ang) * r) + w * (math.sin(ang) * r))
            rings.append(ring)
    faces = []
    pairs = list(zip(rings, rings[1:]))
    if loop:
        pairs.append((rings[-1], rings[0]))
    for r0, r1 in pairs:
        if len(r0) == 1 and len(r1) == 1:
            continue
        if len(r0) == 1:
            for k in range(n):
                faces.append((r0[0], r1[k], r1[(k + 1) % n]))
        elif len(r1) == 1:
            for k in range(n):
                faces.append((r0[k], r1[0], r0[(k + 1) % n]))
        else:
            for k in range(n):
                j = (k + 1) % n
                faces.append((r0[k], r0[j], r1[j], r1[k]))
    if not loop:
        if len(rings[0]) > 1:
            faces.append(tuple(reversed(rings[0])))
        if len(rings[-1]) > 1:
            faces.append(tuple(rings[-1]))
    return _pyd(name, verts, faces, mat, smooth)


def _torus(name, center, axis, R, r, mat, n=28, m=8, smooth=True):
    c = Vector(center)
    a, u, w = _basis(axis)
    verts = []
    for i in range(n):
        ang = 2.0 * math.pi * i / n
        radial = u * math.cos(ang) + w * math.sin(ang)
        rc = c + radial * R
        for j in range(m):
            phi = 2.0 * math.pi * j / m
            verts.append(rc + radial * (math.cos(phi) * r) + a * (math.sin(phi) * r))
    faces = []
    for i in range(n):
        i2 = (i + 1) % n
        for j in range(m):
            j2 = (j + 1) % m
            faces.append((i * m + j, i2 * m + j, i2 * m + j2, i * m + j2))
    return _pyd(name, verts, faces, mat, smooth)


def _rivet(name, base, axis, m, r=0.0072):
    a = Vector(axis).normalized()
    prof = [(0.0, r), (0.0018, r * 0.94), (0.0034, r * 0.62), (0.0042, 0.0)]
    return _lathe(name, base, a, prof, m["metal"], n=8, smooth=False)


def _panel(name, pts_xz, y_fn, thickness, mat, smooth=False):
    """XZ 平面多边形沿 +Y 拉出厚度；y_fn(x, z) 给出前表面。"""
    n = len(pts_xz)
    fv = [(x, y_fn(x, z), z) for (x, z) in pts_xz]
    bv = [(x, y_fn(x, z) + thickness, z) for (x, z) in pts_xz]
    verts = fv + bv
    faces = [list(range(n)), list(range(2 * n - 1, n - 1, -1))]
    for i in range(n):
        j = (i + 1) % n
        faces.append((i, j, n + j, n + i))
    return _pyd(name, verts, faces, mat, smooth)


def _strap(name, pts, width, depth, mat):
    """沿折线铺的扁平绑带（每段一根方截面棱条）。"""
    out = []
    for i in range(len(pts) - 1):
        out.append(F._beam("%s_%d" % (name, i), pts[i], pts[i + 1], width, depth, mat))
    return out


# ============================================================ 材质（只用运行时已覆写的槽名前缀）

def build_materials():
    mask = _mat("MatBossMask", (0.020, 0.020, 0.022), 0.0, 0.66)
    return {
        "cloth": _mat("MatBossCloth", (0.062, 0.065, 0.062), 0.0, 0.92),
        "plate": _mat("MatBossPlate", (0.050, 0.052, 0.058), 0.32, 0.52),
        "panel": _mat("MatBossPanel", (0.098, 0.100, 0.112), 0.38, 0.46),
        "metal": _mat("MatBossMetal", (0.170, 0.172, 0.182), 0.84, 0.32),
        "mask": mask,
        # 镜片：走已覆写的金属槽前缀（深色镀膜玻璃的冷反光），不是新槽名。
        "lens": _mat("MatBossMetal", (0.120, 0.128, 0.140), 0.88, 0.22),
        "glove": _mat("MatBossGlove", (0.055, 0.054, 0.052), 0.0, 0.74),
    }


# ============================================================ 头部：防毒面具 + 战术头盔

HEAD_CY = 0.004

MASK_PROFILE = [
    (1.492, 0.038, 0.048),
    (1.505, 0.058, 0.078),
    (1.530, 0.079, 0.100),
    (1.565, 0.093, 0.117),
    (1.615, 0.102, 0.129),
    (1.670, 0.107, 0.133),
    (1.720, 0.107, 0.134),
    (1.760, 0.104, 0.129),
    (1.790, 0.098, 0.118),
    (1.808, 0.092, 0.106),
]
MASK_Z = [1.492, 1.505, 1.522, 1.542, 1.565, 1.592, 1.620, 1.650, 1.680, 1.708, 1.736, 1.760, 1.780, 1.796, 1.808]


def _mask_r(z):
    P = MASK_PROFILE
    if z <= P[0][0]:
        return P[0][1], P[0][2]
    for a, b in zip(P, P[1:]):
        if z <= b[0]:
            t = (z - a[0]) / (b[0] - a[0])
            return a[1] + (b[1] - a[1]) * t, a[2] + (b[2] - a[2]) * t
    return P[-1][1], P[-1][2]


def _mask_pt(z, phi_deg, off=0.0):
    rx, ry = _mask_r(z)
    p = math.radians(phi_deg)
    return Vector(((rx + off) * math.sin(p), HEAD_CY - (ry + off) * math.cos(p), z))


HELMET_PROFILE = [
    (1.575, 0.116, 0.129, 0.014),
    (1.620, 0.124, 0.139, 0.011),
    (1.700, 0.134, 0.151, 0.008),
    (1.770, 0.137, 0.155, 0.006),
    (1.825, 0.131, 0.151, 0.006),
    (1.865, 0.115, 0.135, 0.007),
    (1.895, 0.091, 0.107, 0.008),
    (1.914, 0.060, 0.070, 0.009),
    (1.924, 0.030, 0.035, 0.010),
    (1.928, 0.008, 0.009, 0.010),
]
HELMET_TOP = 1.928
HELMET_EDGE = [
    (0, 1.800), (18, 1.792), (38, 1.755), (56, 1.700), (72, 1.646),
    (88, 1.606), (104, 1.590), (125, 1.585), (148, 1.592), (165, 1.602), (180, 1.609),
]


def _helm_r(z):
    P = HELMET_PROFILE
    if z <= P[0][0]:
        return P[0][1], P[0][2], P[0][3]
    for a, b in zip(P, P[1:]):
        if z <= b[0]:
            t = (z - a[0]) / (b[0] - a[0])
            return (a[1] + (b[1] - a[1]) * t, a[2] + (b[2] - a[2]) * t, a[3] + (b[3] - a[3]) * t)
    return P[-1][1], P[-1][2], P[-1][3]


def _helm_edge_z(theta_deg):
    a = abs(theta_deg)
    E = HELMET_EDGE
    for p, q in zip(E, E[1:]):
        if a <= q[0]:
            t = (a - p[0]) / (q[0] - p[0])
            return p[1] + (q[1] - p[1]) * t
    return E[-1][1]


def _helm_pt(theta_deg, z, off=0.0):
    rx, ry, cy = _helm_r(z)
    th = math.radians(theta_deg)
    return Vector(((rx + off) * math.sin(th), cy - (ry + off) * math.cos(th), z))


def _helm_surface_z(x, y, z_hi=HELMET_TOP - 0.002, z_lo=1.60):
    z = z_hi
    while z >= z_lo:
        rx, ry, cy = _helm_r(z)
        if (x / rx) ** 2 + ((y - cy) / ry) ** 2 <= 1.0:
            return z
        z -= 0.0015
    return None


def build_helmet(m):
    plate, panel, metal, mask = m["plate"], m["panel"], m["metal"], m["mask"]
    parts = []
    add = parts.append

    # ---- 盔顶壳体：随角度变化的下沿（前额高、耳侧低、后颈护片）----
    nc, nr = 40, 16
    thick = 0.014
    rows = []
    for i in range(nr + 1):
        s = i / float(nr)
        row = []
        for j in range(nc):
            th = -180.0 + 360.0 * j / nc
            zb = _helm_edge_z(th)
            z = zb + (HELMET_TOP - zb) * (s ** 0.95)
            if i == nr:
                z = HELMET_TOP
            row.append((th, z))
        rows.append(row)

    verts = []
    # outer
    for row in rows:
        for (th, z) in row:
            p = _helm_pt(th, z)
            verts.append((p.x, p.y, p.z))
    base_in = len(verts)
    # inner
    for i, row in enumerate(rows):
        for (th, z) in row:
            rx, ry, cy = _helm_r(z)
            zi = z - (0.012 if i == nr else 0.0)
            rxi, ryi = rx - thick, ry - thick
            t = math.radians(th)
            verts.append((rxi * math.sin(t), cy - ryi * math.cos(t), zi))
    n = len(rows) * nc

    def oi(i, j):
        return i * nc + (j % nc)

    def ii(i, j):
        return n + i * nc + (j % nc)

    faces = []
    for i in range(nr):
        for j in range(nc):
            faces.append((oi(i, j), oi(i, j + 1), oi(i + 1, j + 1), oi(i + 1, j)))
            faces.append((ii(i, j), ii(i + 1, j), ii(i + 1, j + 1), ii(i, j + 1)))
    for j in range(nc):
        faces.append((oi(0, j), oi(0, j + 1), ii(0, j + 1), ii(0, j)))
        faces.append((oi(nr, j), ii(nr, j), ii(nr, j + 1), oi(nr, j + 1)))
    add(_pyd("HelmetShell", verts, faces, plate, smooth=True))

    # ---- 下沿压边：整圈加厚包边（略亮枪钢色，前额高、耳侧低、后颈护片）----
    nrim = 72
    rverts = []
    for k in range(nrim):
        th = -180.0 + 360.0 * k / nrim
        zb = _helm_edge_z(th)
        for (zz, off) in ((zb + 0.001, 0.0045), (zb + 0.025, 0.0045),
                          (zb + 0.001, -0.006), (zb + 0.025, -0.006)):
            p = _helm_pt(th, zz, off)
            rverts.append((p.x, p.y, p.z))
    rfaces = []

    def _strip(ia, ib):
        for k in range(nrim):
            k2 = (k + 1) % nrim
            rfaces.append((4 * k + ia, 4 * k + ib, 4 * k2 + ib, 4 * k2 + ia))

    _strip(0, 1)   # 外侧面
    _strip(1, 3)   # 顶面
    _strip(3, 2)   # 内侧面
    _strip(2, 0)   # 底面
    add(_pyd("HelmetRimBand", rverts, rfaces, metal, smooth=False))

    # ---- 盔壳加强筋：中间一条 + 两侧各一条，从前额翻过盔顶延伸到后脑 ----
    for ridx, rx_off in enumerate((0.0, -0.074, 0.074)):
        zmin = 1.842 if abs(rx_off) < 1e-6 else 1.820
        ys = []
        y = -0.150
        while y <= 0.150:
            z = _helm_surface_z(rx_off, y)
            if z is not None and z > zmin:
                ys.append(y)
            y += 0.001
        if len(ys) < 8:
            continue
        y0, y1 = ys[0] + 0.004, ys[-1] - 0.004
        pts = []
        for k in range(14):
            yy = y0 + (y1 - y0) * k / 13.0
            zz = _helm_surface_z(rx_off, yy)
            if zz is None:
                continue
            pts.append((rx_off, yy, zz - 0.0005))
        if len(pts) >= 2:
            add(F._flat_tube("HelmetRidge_%d" % ridx, pts, 0.0070, plate, sides=8, end_radius=0.0032))

    # ---- 前额夜视仪底座（圆形螺点，常见战术头盔配置）----
    add(_box("HelmetShroud", (0.0, -0.146, 1.823), (0.062, 0.024, 0.050),
             panel, (-7.0, 0.0, 0.0), 0.010, 2))
    add(_rivet("HelmetShroudBolt", (0.0, -0.1585, 1.823), (0.0, -0.992, 0.122), m, r=0.0072))

    # ---- 两侧导轨 + 包耳护盖（双层）----
    for sgn in (-1.0, 1.0):
        s = int(sgn)
        add(_box("HelmetRail_%d" % s, (sgn * 0.135, 0.012, 1.722), (0.018, 0.150, 0.028),
                 panel, (0.0, sgn * 2.0, 0.0), 0.008, 2))
        add(_box("HelmetEar_%d" % s, (sgn * 0.126, 0.012, 1.640), (0.036, 0.104, 0.122),
                 plate, (0.0, sgn * 4.0, 0.0), 0.024, 3))
        add(_box("HelmetEarPad_%d" % s, (sgn * 0.142, 0.012, 1.638), (0.016, 0.070, 0.084),
                 panel, (0.0, sgn * 4.0, 0.0), 0.014, 2))

    # ---- 后颈护片 ----
    add(_box("HelmetNape", (0.0, 0.116, 1.594), (0.196, 0.078, 0.094),
             plate, (12.0, 0.0, 0.0), 0.026, 3))

    # ---- 太阳穴铆钉 ----
    for sgn in (-1.0, 1.0):
        s = int(sgn)
        th = sgn * 64.0
        z = 1.744
        p = _helm_pt(th, z, -0.002)
        rx, ry, cy = _helm_r(z)
        t = math.radians(th)
        nrm = Vector((ry * math.sin(t), -rx * math.cos(t), 0.10)).normalized()
        add(_rivet("HelmetRivet_%d" % s, p, nrm, m, r=0.0072))
    return parts


def build_mask_head(m):
    cloth, plate, panel, metal, mask, lens = (
        m["cloth"], m["plate"], m["panel"], m["metal"], m["mask"], m["lens"])
    parts = []
    add = parts.append

    # ---------- 内层头套（巴拉克拉法头套，无皮肤，封住头盔/面具/护颈之间的接缝） ----------
    # 颈段保留战术布料（MatBossCloth）；1.585 以上整个头部内衬改用面罩橡胶（MatBossMask）：
    # 脸窗区域（y 1.60..1.78）不允许出现任何内层布料顶点，橡胶也与面罩/头盔成一体。
    add(_loft("BossHoodNeck", [
        {"t": 1.430, "u": 0.080, "v": 0.086, "w": 0.086, "sq": 0.22, "off": HEAD_CY},
        {"t": 1.480, "u": 0.086, "v": 0.094, "w": 0.094, "sq": 0.18, "off": HEAD_CY},
        {"t": 1.530, "u": 0.091, "v": 0.102, "w": 0.101, "sq": 0.15, "off": HEAD_CY},
        {"t": 1.585, "u": 0.095, "v": 0.110, "w": 0.109, "sq": 0.13, "off": HEAD_CY},
    ], cloth, n=20, smooth=True))
    add(_loft("BossHeadSeal", [
        {"t": 1.585, "u": 0.094, "v": 0.109, "w": 0.108, "sq": 0.13, "off": HEAD_CY},
        {"t": 1.610, "u": 0.096, "v": 0.112, "w": 0.111, "sq": 0.12, "off": HEAD_CY},
        {"t": 1.690, "u": 0.098, "v": 0.115, "w": 0.113, "sq": 0.12, "off": HEAD_CY},
        {"t": 1.760, "u": 0.097, "v": 0.112, "w": 0.110, "sq": 0.12, "off": HEAD_CY},
        {"t": 1.800, "u": 0.094, "v": 0.106, "w": 0.105, "sq": 0.12, "off": HEAD_CY},
        {"t": 1.850, "u": 0.072, "v": 0.082, "w": 0.081, "sq": 0.10, "off": HEAD_CY},
        {"t": 1.880, "u": 0.028, "v": 0.032, "w": 0.032, "sq": 0.05, "off": HEAD_CY},
    ], mask, n=20, smooth=True))

    # ---------- 全脸橡胶面罩壳（包住眉弓/两颊/下巴，绕到耳前） ----------
    nc = 31
    shell_thick = 0.012
    verts = []
    for off in (0.0, -shell_thick):
        for z in MASK_Z:
            for j in range(nc):
                phi = -104.0 + 208.0 * j / (nc - 1)
                p = _mask_pt(z, phi, off)
                verts.append((p.x, p.y, p.z))
    n_shell = len(MASK_Z) * nc

    def o(i, j):
        return i * nc + j

    def inn(i, j):
        return n_shell + i * nc + j

    faces = []
    nz = len(MASK_Z)
    for i in range(nz - 1):
        for j in range(nc - 1):
            faces.append((o(i, j), o(i, j + 1), o(i + 1, j + 1), o(i + 1, j)))
            faces.append((inn(i, j), inn(i + 1, j), inn(i + 1, j + 1), inn(i, j + 1)))
    for j in range(nc - 1):
        faces.append((o(0, j), o(0, j + 1), inn(0, j + 1), inn(0, j)))
        faces.append((o(nz - 1, j), inn(nz - 1, j), inn(nz - 1, j + 1), o(nz - 1, j + 1)))
    for i in range(nz - 1):
        faces.append((o(i, 0), inn(i, 0), inn(i + 1, 0), o(i + 1, 0)))
        faces.append((o(i, nc - 1), o(i + 1, nc - 1), inn(i + 1, nc - 1), inn(i, nc - 1)))
    add(_pyd("BossMaskFacepiece", verts, faces, mask, smooth=True))

    # ---------- 口鼻部突出的橡胶呼吸杯（鼻梁收窄，口鼻处前凸） ----------
    add(_loft("BossMaskMuzzle", [
        {"t": 1.728, "u": 0.016, "v": 0.020, "w": 0.010, "off": -0.110, "sq": 0.36},
        {"t": 1.714, "u": 0.020, "v": 0.026, "w": 0.016, "off": -0.114, "sq": 0.40},
        {"t": 1.696, "u": 0.026, "v": 0.030, "w": 0.026, "off": -0.114, "sq": 0.45},
        {"t": 1.671, "u": 0.034, "v": 0.032, "w": 0.034, "off": -0.114, "sq": 0.48},
        {"t": 1.646, "u": 0.044, "v": 0.034, "w": 0.040, "off": -0.114, "sq": 0.50},
        {"t": 1.617, "u": 0.052, "v": 0.036, "w": 0.044, "off": -0.114, "sq": 0.52},
        {"t": 1.588, "u": 0.054, "v": 0.036, "w": 0.045, "off": -0.113, "sq": 0.52},
        {"t": 1.557, "u": 0.050, "v": 0.034, "w": 0.041, "off": -0.111, "sq": 0.50},
        {"t": 1.526, "u": 0.040, "v": 0.030, "w": 0.032, "off": -0.108, "sq": 0.46},
        {"t": 1.500, "u": 0.028, "v": 0.024, "w": 0.022, "off": -0.098, "sq": 0.40},
        {"t": 1.484, "u": 0.014, "v": 0.014, "w": 0.010, "off": -0.086, "sq": 0.35},
    ], mask, n=18, smooth=True))

    # ---------- 双圆镜片：黑色橡胶密封圈 + 金属压圈 + 微凸深色镜片 + 4 颗压圈螺丝 ----------
    for sgn in (-1.0, 1.0):
        s = int(sgn)
        base = Vector((sgn * 0.053, -0.111, 1.700))
        axis = Vector((sgn * 0.190, -0.981, 0.045)).normalized()
        a, u, w = _basis(axis)
        tag = "BossLens_%d" % s
        # 橡胶密封垫
        add(_torus(tag + "_Gasket", base + a * 0.001, a, 0.0392, 0.0056, mask, n=28, m=8))
        # 金属压圈（带倒角的闭合环截面）
        ring_prof = [(0.003, 0.0320), (0.016, 0.0306), (0.021, 0.0328),
                     (0.020, 0.0378), (0.010, 0.0418), (0.002, 0.0404)]
        add(_lathe(tag + "_Rim", base, a, ring_prof, metal, n=32, smooth=True, loop=True))
        # 镜片（微凸）
        glass_prof = [(0.008, 0.0322), (0.018, 0.0322), (0.0215, 0.0300), (0.0255, 0.0245),
                      (0.0285, 0.0165), (0.0302, 0.0080), (0.0308, 0.0)]
        add(_lathe(tag + "_Glass", base, a, glass_prof, lens, n=28, smooth=True))
        # 内唇压边
        add(_torus(tag + "_Lip", base + a * 0.0212, a, 0.0304, 0.0026, metal, n=28, m=6))
        # 压圈螺丝
        for k in range(4):
            ang = math.radians(45.0 + 90.0 * k)
            radial = u * math.cos(ang) + w * math.sin(ang)
            pos = base + a * 0.0208 + radial * 0.0354
            bolt = [(0.0, 0.0046), (0.0020, 0.0044), (0.0034, 0.0032), (0.0044, 0.0)]
            add(_lathe("%s_Bolt_%d" % (tag, k), pos, a, bolt, metal, n=6, smooth=False))

    # ---------- 呼气阀 / 通话膜片：金属压圈 + 横向栅条 ----------
    vc = Vector((0.0, -0.150, 1.588))
    va = Vector((0.0, -1.0, 0.0))
    add(_lathe("BossValveBody", vc, va, [
        (0.0, 0.0), (0.0, 0.034), (0.004, 0.040), (0.010, 0.043), (0.024, 0.042),
        (0.031, 0.038), (0.034, 0.033), (0.0345, 0.0)], mask, n=28, smooth=True))
    add(_torus("BossValveRing", vc + va * 0.0315, va, 0.0352, 0.0040, metal, n=28, m=8))
    add(_lathe("BossValveFace", vc, va, [
        (0.031, 0.0), (0.031, 0.030), (0.0375, 0.030), (0.0395, 0.026), (0.040, 0.0)],
        mask, n=24, smooth=True))
    for i, dz in enumerate((-0.020, -0.010, 0.0, 0.010, 0.020)):
        half = math.sqrt(max(0.0001, 0.0294 ** 2 - dz * dz))
        add(_box("BossValveBar_%d" % i, (0.0, -0.1925, 1.588 + dz),
                 (half * 2.0, 0.0075, 0.0056), metal, (0.0, 0.0, 0.0), 0.0022, 1))

    # ---------- 两侧标准圆柱滤毒罐（分段环、边缘盖、固定带、底盖环） ----------
    for sgn in (-1.0, 1.0):
        s = int(sgn)
        fbase = Vector((sgn * 0.076, -0.074, 1.590))
        fa = Vector((sgn * 0.58, -0.52, -0.63)).normalized()
        ftag = "BossFilter_%d" % s
        # 橡胶旋口座
        add(_lathe(ftag + "_Socket", fbase, fa, [
            (-0.014, 0.0), (-0.014, 0.036), (0.002, 0.036), (0.009, 0.0385),
            (0.016, 0.0385), (0.018, 0.0)], mask, n=20, smooth=True))
        # 罐体
        add(_lathe(ftag + "_Can", fbase, fa, [
            (0.012, 0.0), (0.012, 0.0415), (0.018, 0.0465), (0.027, 0.0475),
            (0.033, 0.0440), (0.061, 0.0440), (0.065, 0.0410), (0.067, 0.0)],
            panel, n=24, smooth=True))
        # 分段环 / 固定带 / 后前金属压环
        add(_torus(ftag + "_RearBand", fbase + fa * 0.020, fa, 0.0452, 0.0040, metal, n=28, m=8))
        add(_torus(ftag + "_MidSeam", fbase + fa * 0.033, fa, 0.0442, 0.0026, metal, n=28, m=6))
        add(_torus(ftag + "_RetainBand", fbase + fa * 0.047, fa, 0.0452, 0.0030, mask, n=28, m=6))
        add(_torus(ftag + "_FrontBand", fbase + fa * 0.0605, fa, 0.0445, 0.0038, metal, n=28, m=8))
        # 金属端盖
        add(_lathe(ftag + "_Cap", fbase, fa, [
            (0.058, 0.0), (0.058, 0.0415), (0.063, 0.0425), (0.069, 0.0400),
            (0.073, 0.0320), (0.0755, 0.0200), (0.076, 0.0)], metal, n=24, smooth=True))
        add(_torus(ftag + "_CapGroove", fbase + fa * 0.0745, fa, 0.0225, 0.0018, mask, n=24, m=6))
        add(_lathe(ftag + "_Hub", fbase, fa, [
            (0.073, 0.0), (0.073, 0.0090), (0.0790, 0.0080), (0.0805, 0.0050), (0.0808, 0.0)],
            mask, n=12, smooth=True))

    # ---------- 头带：面罩两侧耳前接口齐平接入包耳护盖（短带，不绕盔顶） ----------
    for sgn in (-1.0, 1.0):
        s = int(sgn)
        add(F._beam("BossMaskStrap_%d" % s, (sgn * 0.100, 0.020, 1.648), (sgn * 0.132, 0.022, 1.652), 0.030, 0.010, mask))
        add(F._beam("BossMaskStrapLower_%d" % s, (sgn * 0.098, 0.022, 1.598), (sgn * 0.130, 0.024, 1.602), 0.026, 0.010, mask))

    # ---------- 护喉 / 护颈 ----------
    add(_loft("BossGorget", [
        {"t": 1.420, "u": 0.196, "v": 0.142, "w": 0.136, "sq": 0.60},
        {"t": 1.448, "u": 0.170, "v": 0.128, "w": 0.122, "sq": 0.52},
        {"t": 1.478, "u": 0.136, "v": 0.110, "w": 0.104, "sq": 0.44},
        {"t": 1.505, "u": 0.108, "v": 0.096, "w": 0.092, "sq": 0.38},
    ], plate, n=16))
    add(_loft("BossGorgetRim", [
        {"t": 1.492, "u": 0.111, "v": 0.099, "w": 0.095, "sq": 0.38},
        {"t": 1.503, "u": 0.118, "v": 0.105, "w": 0.100, "sq": 0.38},
        {"t": 1.514, "u": 0.111, "v": 0.098, "w": 0.094, "sq": 0.38},
    ], metal, n=16))
    add(_box("BossThroatPlate", (0.0, -0.124, 1.452), (0.130, 0.036, 0.076),
             plate, (-16.0, 0.0, 0.0), 0.020, 2))
    for sgn in (-1.0, 1.0):
        add(_rivet("BossThroatRivet_%d" % int(sgn), (sgn * 0.042, -0.1365, 1.476),
                   (0.0, -0.96, 0.28), m, r=0.0062))
    return parts


# ============================================================ 身体：干净重型板甲

def build_elite_body(m):
    cloth, plate, panel, metal, mask = (
        m["cloth"], m["plate"], m["panel"], m["metal"], m["mask"])
    parts = []
    add = parts.append

    # ---------- 贴身重型战术服（打底，无皮肤） ----------
    add(_loft("EliteTorsoCore", [
        {"t": 0.78, "u": 0.154, "v": 0.112, "w": 0.112, "sq": 0.5},
        {"t": 0.90, "u": 0.146, "v": 0.106, "w": 0.104, "sq": 0.5},
        {"t": 1.00, "u": 0.156, "v": 0.116, "w": 0.114, "sq": 0.55},
        {"t": 1.12, "u": 0.190, "v": 0.136, "w": 0.130, "sq": 0.6},
        {"t": 1.26, "u": 0.230, "v": 0.158, "w": 0.148, "sq": 0.65},
        {"t": 1.38, "u": 0.240, "v": 0.152, "w": 0.142, "sq": 0.65},
        {"t": 1.46, "u": 0.196, "v": 0.124, "w": 0.122, "sq": 0.55},
        {"t": 1.52, "u": 0.108, "v": 0.094, "w": 0.094, "sq": 0.4},
    ], cloth, n=12))
    add(_loft("EliteJacketHem", [
        {"t": 0.800, "u": 0.176, "v": 0.130, "w": 0.130, "sq": 0.5},
        {"t": 0.880, "u": 0.168, "v": 0.124, "w": 0.122, "sq": 0.5},
        {"t": 0.965, "u": 0.162, "v": 0.120, "w": 0.118, "sq": 0.5},
    ], cloth, n=12))

    # ---------- 头部（防毒面具 + 头盔 + 护喉 + 头套） ----------
    for obj in build_mask_head(m):
        add(obj)
    for obj in build_helmet(m):
        add(obj)

    # ---------- 胸甲：主胸板 + 盾形中央胸甲 + 胸骨脊条 ----------
    chest_pts = [(-0.100, 1.448), (0.100, 1.448), (0.160, 1.404), (0.176, 1.336), (0.154, 1.258),
                 (0.100, 1.218), (-0.100, 1.218), (-0.154, 1.258), (-0.176, 1.336), (-0.160, 1.404)]
    add(_panel("BossBreastplateCore", chest_pts,
               lambda x, z: -0.226 + 1.35 * x * x + 0.105 * (z - 1.330), 0.070, plate))
    keel_pts = [(-0.070, 1.440), (0.070, 1.440), (0.108, 1.400), (0.120, 1.335), (0.100, 1.268),
                (0.052, 1.222), (-0.052, 1.222), (-0.100, 1.268), (-0.120, 1.335), (-0.108, 1.400)]
    add(_panel("BossChestKeel", keel_pts,
               lambda x, z: -0.236 + 1.5 * x * x + 0.105 * (z - 1.330), 0.030, panel))
    # 胸甲上角铆钉
    for sgn in (-1.0, 1.0):
        add(_rivet("BossChestRivet_%d" % int(sgn), (sgn * 0.086, -0.2190, 1.408),
                   (sgn * 0.248, -0.96, 0.10), m, r=0.0072))

    # ---------- 腹甲：两片叠层 ----------
    add(_box("BossAbPlateA", (0.0, -0.172, 1.186), (0.268, 0.064, 0.130),
             plate, (6.0, 0.0, 0.0), 0.028, 3))
    add(_box("BossAbPlateB", (0.0, -0.152, 1.086), (0.228, 0.052, 0.082),
             plate, (10.0, 0.0, 0.0), 0.020, 2))

    # ---------- 侧围：肋侧护板 + 腰侧甲片 ----------
    for sgn in (-1.0, 1.0):
        s = int(sgn)
        add(_box("BossRibGuard_%d" % s, (sgn * 0.216, -0.048, 1.318), (0.082, 0.238, 0.190),
                 plate, (0.0, 0.0, 0.0), 0.030, 3))
        add(_box("BossFlankLame_%d" % s, (sgn * 0.196, 0.036, 1.186), (0.072, 0.196, 0.120),
                 plate, (0.0, 0.0, 0.0), 0.026, 2))

    # ---------- 背甲：背板 + 上背板 + 脊柱脊条 + 下背板 ----------
    add(_box("BossBackPlate", (0.0, 0.178, 1.322), (0.320, 0.070, 0.320),
             plate, (4.0, 0.0, 0.0), 0.036, 3))
    add(_box("BossBackUpper", (0.0, 0.196, 1.414), (0.238, 0.048, 0.104),
             plate, (12.0, 0.0, 0.0), 0.024, 2))
    add(_box("BossSpinePlate", (0.0, 0.214, 1.300), (0.070, 0.030, 0.240),
             panel, (4.0, 0.0, 0.0), 0.014, 2))
    add(_box("BossLowerBackPlate", (0.0, 0.160, 1.118), (0.240, 0.050, 0.108),
             plate, (-6.0, 0.0, 0.0), 0.024, 2))

    # ---------- 肩带（胸背连接）+ 双层紧凑圆角护肩（无刺） ----------
    for sgn in (-1.0, 1.0):
        s = int(sgn)
        add(_box("BossYokeStrap_%d" % s, (sgn * 0.126, 0.006, 1.462), (0.086, 0.270, 0.040),
                 panel, (0.0, sgn * 8.0, 0.0), 0.018, 2))
        add(_box("BossPauldronTop_%d" % s, (sgn * 0.232, 0.000, 1.450), (0.152, 0.256, 0.108),
                 plate, (0.0, sgn * 16.0, 0.0), 0.042, 3))
        add(_box("BossPauldronLame_%d" % s, (sgn * 0.290, 0.000, 1.378), (0.112, 0.236, 0.100),
                 panel, (0.0, sgn * 30.0, 0.0), 0.034, 3))
        add(_box("BossPauldronCap_%d" % s, (sgn * 0.320, 0.000, 1.316), (0.080, 0.204, 0.072),
                 plate, (0.0, sgn * 40.0, 0.0), 0.028, 2))

    # ---------- 腰带 + 带扣 ----------
    add(_loft("BossBelt", [
        {"t": 0.950, "u": 0.184, "v": 0.138, "w": 0.134, "sq": 0.55},
        {"t": 1.035, "u": 0.178, "v": 0.132, "w": 0.129, "sq": 0.55},
    ], panel, n=12))
    add(_box("BossBeltBuckle", (0.0, -0.142, 0.994), (0.078, 0.022, 0.052),
             metal, (0.0, 0.0, 0.0), 0.008, 2))
    add(_box("BossBuckleInset", (0.0, -0.1545, 0.994), (0.042, 0.006, 0.028),
             plate, (0.0, 0.0, 0.0), 0.003, 1))

    # ---------- 甲裙：前中片 + 前侧大腿片 + 外侧髋甲 + 后片（宽片互叠、下垂到大腿中段） ----------
    add(_box("BossFauldCenter", (0.0, -0.140, 0.893), (0.150, 0.030, 0.180),
             panel, (-7.0, 0.0, 0.0), 0.024, 3))
    add(_box("BossRearTasset", (0.0, 0.134, 0.893), (0.214, 0.030, 0.172),
             plate, (7.0, 0.0, 0.0), 0.024, 3))
    for sgn in (-1.0, 1.0):
        s = int(sgn)
        add(_box("BossFrontTasset_%d" % s, (sgn * 0.148, -0.126, 0.892), (0.128, 0.028, 0.172),
                 plate, (-7.0, 0.0, sgn * -7.0), 0.022, 3))
        add(_box("BossHipCuisse_%d" % s, (sgn * 0.266, 0.004, 0.832), (0.036, 0.200, 0.238),
                 panel, (0.0, sgn * 4.0, 0.0), 0.022, 3))

    # ---------- 双腿：贴身战术裤 + 大腿正板 + 硬壳护膝 + 胫甲 + 装甲靴 ----------
    for sgn in (-1.0, 1.0):
        s = int(sgn)
        ox = sgn * 0.155
        add(_shift(_loft("BossThigh_%d" % s, [
            {"t": 0.96, "u": 0.112, "v": 0.116, "w": 0.112, "sq": 0.35},
            {"t": 0.86, "u": 0.113, "v": 0.115, "w": 0.112, "sq": 0.35},
            {"t": 0.72, "u": 0.105, "v": 0.107, "w": 0.102, "sq": 0.32},
            {"t": 0.58, "u": 0.093, "v": 0.095, "w": 0.090, "sq": 0.28},
            {"t": 0.50, "u": 0.087, "v": 0.089, "w": 0.085, "sq": 0.25},
        ], cloth, n=12), ox))
        add(_box("BossThighPlate_%d" % s, (ox, -0.104, 0.742), (0.148, 0.040, 0.260),
                 plate, (0.0, 0.0, 0.0), 0.024, 3))
        add(_box("BossThighRidge_%d" % s, (ox, -0.130, 0.742), (0.032, 0.020, 0.210),
                 panel, (0.0, 0.0, 0.0), 0.008, 2))
        # 护膝：缓冲底垫 + 硬壳膝盖（无外凸绑带）
        add(_box("BossKneePad_%d" % s, (ox, -0.092, 0.474), (0.124, 0.074, 0.150),
                 panel, (0.0, 0.0, 0.0), 0.030, 3))
        add(_box("BossKneeCap_%d" % s, (ox, -0.126, 0.480), (0.088, 0.040, 0.098),
                 metal, (-6.0, 0.0, 0.0), 0.026, 3))
        # 小腿 + 胫甲
        add(_shift(_loft("BossShin_%d" % s, [
            {"t": 0.46, "u": 0.080, "v": 0.084, "w": 0.082, "sq": 0.30},
            {"t": 0.38, "u": 0.084, "v": 0.089, "w": 0.084, "sq": 0.30},
            {"t": 0.26, "u": 0.072, "v": 0.077, "w": 0.073, "sq": 0.28},
            {"t": 0.14, "u": 0.062, "v": 0.066, "w": 0.064, "sq": 0.25},
        ], cloth, n=12), ox))
        add(_box("BossShinGuard_%d" % s, (ox, -0.084, 0.302), (0.112, 0.058, 0.250),
                 panel, (0.0, 0.0, 0.0), 0.024, 3))
        add(_box("BossShinRidge_%d" % s, (ox, -0.116, 0.302), (0.028, 0.020, 0.205),
                 plate, (0.0, 0.0, 0.0), 0.008, 2))
        # 装甲靴：脚踝护板 + 靴筒 + 靴头 + 钢头 + 靴跟 + 鞋底
        add(_box("BossAnkleGuard_%d" % s, (ox, -0.050, 0.118), (0.122, 0.120, 0.086),
                 plate, (8.0, 0.0, 0.0), 0.024, 2))
        add(_shift(_loft("BossBootCollar_%d" % s, [
            {"t": 0.165, "u": 0.074, "v": 0.078, "w": 0.078, "sq": 0.35},
            {"t": 0.110, "u": 0.082, "v": 0.088, "w": 0.086, "sq": 0.40},
            {"t": 0.060, "u": 0.088, "v": 0.092, "w": 0.090, "sq": 0.40},
        ], mask, n=12), ox))
        add(_box("BossBootToe_%d" % s, (ox, -0.120, 0.060), (0.145, 0.245, 0.100),
                 mask, (0.0, 0.0, 0.0), 0.028, 2))
        add(_box("BossBootToeCap_%d" % s, (ox, -0.208, 0.058), (0.130, 0.085, 0.070),
                 panel, (0.0, 0.0, 0.0), 0.022, 2))
        add(_box("BossBootHeel_%d" % s, (ox, 0.052, 0.075), (0.132, 0.130, 0.135),
                 mask, (0.0, 0.0, 0.0), 0.022, 2))
        add(_box("BossBootSole_%d" % s, (ox, -0.062, 0.014), (0.150, 0.365, 0.028),
                 mask, (0.0, 0.0, 0.0), 0.008, 1))
    return parts


# ============================================================ 手臂（单位长度，IK 驱动）

def build_elite_arms(m):
    """重装袖管与圆角护臂：无尖刺、无腕刃、无发光件、无杂物口袋。"""
    cloth, plate, panel, metal, glove = (
        m["cloth"], m["plate"], m["panel"], m["metal"], m["glove"])
    upper = []
    upper.append(_loft("EliteUpperArmCloth", [
        {"t": -0.50, "u": 0.096, "v": 0.098, "w": 0.096, "sq": 0.30},
        {"t": -0.30, "u": 0.098, "v": 0.100, "w": 0.096, "sq": 0.30},
        {"t": 0.00, "u": 0.088, "v": 0.090, "w": 0.086, "sq": 0.28},
        {"t": 0.30, "u": 0.078, "v": 0.080, "w": 0.078, "sq": 0.26},
        {"t": 0.50, "u": 0.075, "v": 0.077, "w": 0.075, "sq": 0.25},
    ], cloth, n=10))
    # 上臂圆角护甲（紧凑、贴臂）
    upper.append(_box("EliteUpperArmGuard", (0.0, -0.004, -0.050), (0.176, 0.180, 0.180),
                      plate, (0.0, 0.0, 0.0), 0.040, 3))
    upper.append(_box("EliteUpperArmBand", (0.0, 0.0, 0.150), (0.172, 0.172, 0.050),
                      panel, (0.0, 0.0, 0.0), 0.016, 2))
    # 护肘：软垫 + 硬壳肘盖
    upper.append(_box("EliteElbowPad", (0.0, 0.010, 0.455), (0.156, 0.164, 0.106),
                      panel, (0.0, 0.0, 0.0), 0.032, 3))
    upper.append(_box("EliteElbowCap", (0.0, 0.010, 0.462), (0.140, 0.170, 0.062),
                      plate, (0.0, 0.0, 0.0), 0.028, 3))

    fore = []
    fore.append(_loft("EliteForeArmCloth", [
        {"t": -0.50, "u": 0.082, "v": 0.084, "w": 0.082, "sq": 0.28},
        {"t": -0.20, "u": 0.076, "v": 0.078, "w": 0.076, "sq": 0.28},
        {"t": 0.10, "u": 0.068, "v": 0.070, "w": 0.068, "sq": 0.26},
        {"t": 0.36, "u": 0.062, "v": 0.062, "w": 0.060, "sq": 0.25},
        {"t": 0.50, "u": 0.060, "v": 0.060, "w": 0.058, "sq": 0.25},
    ], cloth, n=10))
    fore.append(_box("EliteBracerShell", (0.0, -0.008, 0.080), (0.140, 0.128, 0.360),
                     plate, (0.0, 0.0, 0.0), 0.030, 3))
    fore.append(_box("EliteBracerPanel", (0.0, -0.070, 0.100), (0.096, 0.040, 0.240),
                     panel, (0.0, 0.0, 0.0), 0.018, 2))
    fore.append(_box("EliteWristCuff", (0.0, 0.0, 0.430), (0.136, 0.136, 0.075),
                     panel, (0.0, 0.0, 0.0), 0.022, 2))
    fore.append(_box("EliteWristStrap", (0.0, 0.0, 0.385), (0.138, 0.138, 0.026),
                     cloth, (0.0, 0.0, 0.0), 0.006, 1))
    return C.join_objects(upper, "BossUpperArm"), C.join_objects(fore, "BossForeArm")


def build_elite_gloves(m):
    """写实战术手套：无指节尖刺、无发光腕环。"""
    glove, plate, panel, metal = m["glove"], m["plate"], m["panel"], m["metal"]
    out = []
    for hand in ("BossGloveR", "BossGloveL"):
        parts = []
        parts.append(_loft(hand + "_Palm", [
            {"t": -0.024, "u": 0.052, "v": 0.030, "w": 0.026, "sq": 0.55},
            {"t": 0.010, "u": 0.060, "v": 0.035, "w": 0.030, "sq": 0.55},
            {"t": 0.042, "u": 0.052, "v": 0.028, "w": 0.024, "sq": 0.45},
        ], glove, axis="Y", n=8))
        for i in range(4):
            fx = 0.036 - float(i) * 0.024
            parts.append(F._flat_tube(hand + "_Finger%d" % i,
                                      [(fx, 0.040, -0.002), (fx, 0.070, -0.014),
                                       (fx, 0.090, -0.036), (fx, 0.098, -0.058)],
                                      0.0115, glove, sides=6, end_radius=0.007))
            parts.append(_box(hand + "_KnucklePad%d" % i, (fx, 0.047, 0.036),
                              (0.018, 0.030, 0.018), panel, (0.0, 0.0, 0.0), 0.007, 2))
        parts.append(F._flat_tube(hand + "_Thumb",
                                  [(0.042, -0.012, -0.002), (0.058, 0.004, -0.008),
                                   (0.062, 0.026, -0.016), (0.052, 0.040, -0.026)],
                                  0.0125, glove, sides=6, end_radius=0.007))
        parts.append(_box(hand + "_BackPlate", (0.0, 0.034, 0.030),
                          (0.092, 0.020, 0.064), panel, (0.0, 0.0, 0.0), 0.010, 2))
        parts.append(_box(hand + "_Cuff", (0.0, -0.026, 0.030),
                          (0.106, 0.028, 0.068), plate, (0.0, 0.0, 0.0), 0.012, 2))
        out.append(C.join_objects(parts, hand))
    return out


def build_elite():
    C.clear_scene()
    m = build_materials()
    body_parts = build_elite_body(m)
    arm_obj = G.create_armature()
    body = G.join_and_skin(body_parts, arm_obj)
    body.name = "BossMesh"
    upper_arm, fore_arm = build_elite_arms(m)
    gloves = build_elite_gloves(m)
    for obj in [body, upper_arm, fore_arm] + gloves:
        G.add_vertex_colors(obj)
    G.bake_ao(body, rays=16, max_dist=0.30, strength=0.62)
    for obj in gloves:
        G.bake_ao(obj, rays=10, max_dist=0.05, strength=0.7, offset=0.003)
    return body, upper_arm, fore_arm, gloves


def main():
    argv = sys.argv
    argv = argv[argv.index("--") + 1:] if "--" in argv else []
    ap = argparse.ArgumentParser()
    ap.add_argument("--out", required=True)
    args = ap.parse_args(argv)
    os.makedirs(args.out, exist_ok=True)
    body, upper_arm, fore_arm, gloves = build_elite()
    total = 0
    for tag, obj in [("EliteBoss", body), ("EliteUpperArm", upper_arm),
                     ("EliteForeArm", fore_arm)] + [("Elite" + g.name, g) for g in gloves]:
        obj.data.calc_loop_triangles()
        tris = len(obj.data.loop_triangles)
        total += tris
        print("ELITE_BOSS %s tris=%d verts=%d" % (tag, tris, len(obj.data.vertices)))
    print("ELITE_BOSS TOTAL tris=%d" % total)
    out = os.path.join(args.out, "boss_body_elite.glb")
    C.export_glb(out)
    print("ELITE_BOSS exported %s" % out)


if __name__ == "__main__":
    main()
