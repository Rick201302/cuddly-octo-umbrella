"""生涯第 60 章终局 Boss「终局指挥官」专属折面造型生成器。

设计要点：保留恐怖的拟真多眼人脸与尖冠；身体改为写实重装指挥官——
重型战术服、携板背心、弹匣包/电台/水袋、圆角护肩护膝护胫与战术靴，无翼状尖刺/背鳍/披风。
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
import gen_facet_face_real as R  # noqa: E402


def _flat(obj):
    for poly in obj.data.polygons:
        poly.use_smooth = False
    return obj


def _mat(name, color, metallic, roughness, emission=None, strength=2.6):
    mat = C.make_material(name, color, metallic, roughness)
    if emission is not None:
        bsdf = mat.node_tree.nodes.get("Principled BSDF")
        if bsdf:
            for key in ("Emission Color", "Emission"):
                if key in bsdf.inputs:
                    bsdf.inputs[key].default_value = (*emission, 1.0)
                    break
            if "Emission Strength" in bsdf.inputs:
                bsdf.inputs["Emission Strength"].default_value = strength
    return mat


def _box(name, center, size, mat, rot=(0.0, 0.0, 0.0), bevel=0.006, seg=1):
    return _flat(C.bevel_box(name, center, size, mat, bevel, seg, rot))


def _loft(name, sections, mat, axis="Z", n=8):
    return _flat(C.loft(name, sections, mat, axis=axis, n=n))


def _shift(obj, dx, dy=0.0, dz=0.0):
    for v in obj.data.vertices:
        v.co.x += dx
        v.co.y += dy
        v.co.z += dz
    return obj


def _panel_yz(name, pts_yz, x_fn, thickness, mat):
    n = len(pts_yz)
    fv = [(x_fn(y), y, z) for (y, z) in pts_yz]
    bv = [(x_fn(y) + thickness, y, z) for (y, z) in pts_yz]
    verts = fv + bv
    faces = [list(range(n)), list(range(2 * n - 1, n - 1, -1))]
    for i in range(n):
        j = (i + 1) % n
        faces.append((i, j, n + j, n + i))
    return F._pydata(name, verts, faces, mat)


def build_materials():
    mats = {
        "cloth": _mat("MatBossCloth", (0.070, 0.074, 0.068), 0.0, 0.88),
        "plate": _mat("MatBossPlate", (0.040, 0.040, 0.045), 0.30, 0.55),
        "panel": _mat("MatBossPanel", (0.085, 0.086, 0.095), 0.35, 0.46),
        "metal": _mat("MatBossMetal", (0.165, 0.165, 0.175), 0.82, 0.30),
        "mask": _mat("MatBossMask", (0.022, 0.022, 0.025), 0.05, 0.62),
        "glove": _mat("MatBossGlove", (0.055, 0.054, 0.052), 0.05, 0.70),
        "accent": _mat("MatBossAccent", (0.45, 0.025, 0.012), 0.0, 0.35,
                        emission=(0.90, 0.035, 0.012), strength=1.35),
        "skin": R.make_mat("MatBossSkin", (0.46, 0.40, 0.34), 0.0, 0.56),
        "eye": R.make_mat("MatBossEye", (0.62, 0.57, 0.46), 0.0, 0.22),
        "iris": R.make_mat("MatBossIris", (0.55, 0.03, 0.012), 0.0, 0.25,
                           emission=(0.95, 0.055, 0.018), strength=2.2),
        "teeth": R.make_mat("MatBossTeeth", (0.56, 0.50, 0.34), 0.0, 0.46),
        "gum": R.make_mat("MatBossGum", (0.24, 0.055, 0.050), 0.0, 0.52),
        "socket": R.make_mat("MatBossSocket", (0.035, 0.018, 0.016), 0.0, 0.80),
        "scar": R.make_mat("MatBossScar", (0.44, 0.24, 0.22), 0.0, 0.55),
    }
    return mats


def build_elite_body(m):
    """写实重装躯体：重型战术服 + 防弹背心/携板背心 + 弹匣包/电台/水袋 + 护膝护胫战靴。

    不再有翼状肩刺、背鳍、残刃或发光胸核；保留恐怖的拟真头部与尖冠。
    """
    cloth, plate, panel, metal, mask, accent = (
        m["cloth"], m["plate"], m["panel"], m["metal"], m["mask"], m["accent"])
    parts = []
    add = parts.append

    # ---------- 贴身重型战术上衣（肩背胸腹有自然起伏） ----------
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

    # ---------- 防弹背心：前后防弹插板 + 侧围 + 肩带 ----------
    add(_box("EliteCarrierBack", (0.0, 0.176, 1.300), (0.286, 0.058, 0.345),
             panel, (0.0, 0.0, 0.0), 0.022, 2))
    add(_box("ElitePlateFrontUpper", (0.0, -0.180, 1.345), (0.255, 0.055, 0.185),
             panel, (-6.0, 0.0, 0.0), 0.024, 2))
    add(_box("ElitePlateFrontLower", (0.0, -0.173, 1.195), (0.230, 0.052, 0.145),
             panel, (4.0, 0.0, 0.0), 0.020, 2))
    for sgn in (-1.0, 1.0):
        s = int(sgn)
        add(_box("EliteCummerbund_%d" % s, (sgn * 0.188, -0.006, 1.160),
                 (0.078, 0.250, 0.140), plate, (0.0, 0.0, 0.0), 0.022, 2))
        add(_box("EliteShoulderStrapTop_%d" % s, (sgn * 0.118, 0.000, 1.470),
                 (0.076, 0.255, 0.040), panel, (0.0, 0.0, 0.0), 0.014, 2))
        add(_box("EliteShoulderStrapFront_%d" % s, (sgn * 0.115, -0.150, 1.420),
                 (0.074, 0.045, 0.115), panel, (8.0, 0.0, 0.0), 0.012, 2))
        add(_box("EliteShoulderStrapBack_%d" % s, (sgn * 0.115, 0.150, 1.430),
                 (0.074, 0.045, 0.110), panel, (-8.0, 0.0, 0.0), 0.012, 2))
        # 写实重型护肩：圆角缓冲垫 + 下层护板，无尖刺
        add(_box("EliteShoulderBase_%d" % s, (sgn * 0.248, 0.000, 1.428),
                 (0.108, 0.210, 0.080), plate, (0.0, sgn * 8.0, 0.0), 0.017, 2))
        add(_box("EliteShoulderPad_%d" % s, (sgn * 0.300, 0.000, 1.394),
                 (0.078, 0.176, 0.064), panel, (0.0, sgn * 18.0, 0.0), 0.015, 2))

    # ---------- 前胸 MOLLE 织带、弹匣包、行政包、电台 ----------
    for i in range(4):
        z = 1.105 + i * 0.052
        y = -0.208 if z > 1.27 else -0.200
        add(_box("EliteMolleRow_%d" % i, (0.0, y, z), (0.238, 0.012, 0.018),
                 cloth, (0.0, 0.0, 0.0), 0.004, 1))
    for i, px in enumerate((-0.073, 0.0, 0.073)):
        add(_box("EliteMagPouch_%d" % i, (px, -0.218, 1.108), (0.066, 0.060, 0.135),
                 panel, (0.0, 0.0, 0.0), 0.012, 2))
        add(_box("EliteMagFlap_%d" % i, (px, -0.221, 1.170), (0.068, 0.063, 0.036),
                 panel, (0.0, 0.0, 0.0), 0.008, 2))
        add(_box("EliteMagSnap_%d" % i, (px, -0.254, 1.158), (0.012, 0.008, 0.012),
                 metal, (0.0, 0.0, 0.0), 0.002, 1))
    add(_box("EliteAdminPouch", (0.0, -0.212, 1.345), (0.150, 0.040, 0.090),
             panel, (0.0, 0.0, 0.0), 0.012, 2))
    add(_box("EliteAdminZip", (0.0, -0.234, 1.373), (0.125, 0.008, 0.007),
             metal, (0.0, 0.0, 0.0), 0.002, 1))
    add(_box("EliteRadio", (0.138, -0.196, 1.292), (0.054, 0.048, 0.140),
             panel, (0.0, 0.0, 0.0), 0.010, 2))
    add(_box("EliteRadioKnob", (0.138, -0.196, 1.368), (0.026, 0.026, 0.022),
             metal, (0.0, 0.0, 0.0), 0.004, 2))
    add(F._flat_tube("EliteRadioAntenna",
                     [(0.138, -0.190, 1.378), (0.146, -0.176, 1.520), (0.152, -0.166, 1.640)],
                     0.0055, mask, sides=6, end_radius=0.004))
    for i in range(3):
        add(_box("EliteRadioVent_%d" % i, (0.138, -0.222, 1.282 + i * 0.018),
                 (0.032, 0.006, 0.007), mask, (0.0, 0.0, 0.0), 0.002, 1))
    # 肩带斜挎（步枪枪背带）
    add(F._beam("EliteSling", (0.108, -0.180, 1.452), (-0.148, -0.208, 1.075),
                0.034, 0.012, cloth))

    # ---------- 背部水袋、织带；右肩电台/左侧 IFAK ----------
    add(_box("EliteHydrationPack", (0.0, 0.216, 1.280), (0.185, 0.060, 0.235),
             panel, (0.0, 0.0, 0.0), 0.022, 2))
    for i in range(4):
        add(_box("EliteBackMolle_%d" % i, (0.0, 0.248, 1.225 + i * 0.038),
                 (0.160, 0.010, 0.016), cloth, (0.0, 0.0, 0.0), 0.004, 1))
    for i, zn in enumerate((1.195, 1.372)):
        add(_box("ElitePackStrap_%d" % i, (0.0, 0.248, zn), (0.190, 0.014, 0.020),
                 cloth, (0.0, 0.0, 0.0), 0.004, 1))
    add(_box("EliteIfakPouch", (-0.204, -0.020, 1.105), (0.056, 0.118, 0.132),
             cloth, (0.0, 0.0, 0.0), 0.018, 2))
    add(_box("EliteIfakStrap", (-0.234, -0.020, 1.105), (0.007, 0.100, 0.026),
             panel, (0.0, 0.0, 0.0), 0.002, 1))

    # ---------- 围颈战术围巾 ----------
    add(_loft("EliteNeckScarf", [
        {"t": 1.442, "u": 0.144, "v": 0.124, "w": 0.128, "sq": 0.55},
        {"t": 1.478, "u": 0.132, "v": 0.116, "w": 0.120, "sq": 0.5},
        {"t": 1.515, "u": 0.112, "v": 0.102, "w": 0.104, "sq": 0.42},
    ], cloth, n=12))

    # 后颈兜帽/护颈布，遮住后脑与颈部皮肤的背面接缝
    add(_box("EliteNeckWrapBack", (0.0, 0.098, 1.590), (0.196, 0.068, 0.220),
             cloth, (0.0, 0.0, 0.0), 0.030, 2))
    add(_box("EliteHoodRoll", (0.0, 0.124, 1.508), (0.208, 0.075, 0.072),
             cloth, (0.0, 0.0, 0.0), 0.028, 2))

    # ---------- 执勤腰带、腰间杂物包、腿挂枪套 ----------
    add(_loft("EliteBelt", [
        {"t": 0.950, "u": 0.180, "v": 0.136, "w": 0.132, "sq": 0.55},
        {"t": 1.035, "u": 0.174, "v": 0.130, "w": 0.127, "sq": 0.55},
    ], panel, n=12))
    add(_box("EliteBeltBuckle", (0.0, -0.149, 0.994), (0.068, 0.030, 0.058),
             metal, (0.0, 0.0, 0.0), 0.008, 2))
    add(_box("EliteDumpPouch", (-0.186, 0.040, 0.925), (0.060, 0.108, 0.135),
             cloth, (0.0, 0.0, 0.0), 0.016, 2))
    add(_box("EliteBeltPouchR", (0.148, -0.088, 0.938), (0.072, 0.075, 0.118),
             panel, (0.0, 0.0, -8.0), 0.014, 2))
    add(_box("EliteBeltPouchL", (-0.145, -0.092, 0.938), (0.068, 0.070, 0.112),
             panel, (0.0, 0.0, 8.0), 0.014, 2))

    # ---------- 双腿：宽松作战裤、大腿挂板/枪套、护膝、护胫、重靴 ----------
    for sgn in (-1.0, 1.0):
        s = int(sgn)
        ox = sgn * 0.155
        add(_shift(_loft("EliteThigh_%d" % s, [
            {"t": 0.96, "u": 0.112, "v": 0.116, "w": 0.112, "sq": 0.35},
            {"t": 0.86, "u": 0.113, "v": 0.115, "w": 0.112, "sq": 0.35},
            {"t": 0.72, "u": 0.105, "v": 0.107, "w": 0.102, "sq": 0.32},
            {"t": 0.58, "u": 0.093, "v": 0.095, "w": 0.090, "sq": 0.28},
            {"t": 0.50, "u": 0.087, "v": 0.089, "w": 0.085, "sq": 0.25},
        ], cloth, n=12), ox))
        add(_box("EliteThighPanel_%d" % s, (ox, -0.102, 0.752),
                 (0.145, 0.038, 0.275), plate, (0.0, 0.0, 0.0), 0.019, 2))
        add(_box("EliteCargoPocket_%d" % s, (sgn * 0.262, 0.006, 0.722),
                 (0.036, 0.125, 0.165), cloth, (0.0, 0.0, 0.0), 0.014, 2))
        add(_box("EliteCargoFlap_%d" % s, (sgn * 0.266, 0.006, 0.792),
                 (0.038, 0.132, 0.042), panel, (0.0, 0.0, 0.0), 0.010, 2))
        # 护膝（圆角软甲垫）+ 绑带
        add(_box("EliteKneePad_%d" % s, (ox, -0.090, 0.472),
                 (0.122, 0.072, 0.148), panel, (0.0, 0.0, 0.0), 0.028, 2))
        add(_box("EliteKneeStrap_%d" % s, (ox, 0.002, 0.472),
                 (0.196, 0.200, 0.026), cloth, (0.0, 0.0, 0.0), 0.008, 1))
        add(_shift(_loft("EliteShin_%d" % s, [
            {"t": 0.46, "u": 0.080, "v": 0.084, "w": 0.082, "sq": 0.30},
            {"t": 0.38, "u": 0.084, "v": 0.089, "w": 0.084, "sq": 0.30},
            {"t": 0.26, "u": 0.072, "v": 0.077, "w": 0.073, "sq": 0.28},
            {"t": 0.14, "u": 0.062, "v": 0.066, "w": 0.064, "sq": 0.25},
        ], cloth, n=12), ox))
        add(_box("EliteShinGuard_%d" % s, (ox, -0.081, 0.300),
                 (0.108, 0.055, 0.245), panel, (0.0, 0.0, 0.0), 0.020, 2))
        add(_box("EliteShinRib_%d" % s, (ox, -0.111, 0.300),
                 (0.020, 0.018, 0.195), metal, (0.0, 0.0, 0.0), 0.005, 2))
        for i, zs in enumerate((0.232, 0.356)):
            add(_box("EliteShinStrap_%d_%d" % (s, i), (ox, 0.002, zs),
                     (0.166, 0.180, 0.022), cloth, (0.0, 0.0, 0.0), 0.006, 1))
        add(_shift(_loft("EliteBootCollar_%d" % s, [
            {"t": 0.165, "u": 0.074, "v": 0.078, "w": 0.078, "sq": 0.35},
            {"t": 0.110, "u": 0.082, "v": 0.088, "w": 0.086, "sq": 0.40},
            {"t": 0.060, "u": 0.088, "v": 0.092, "w": 0.090, "sq": 0.40},
        ], mask, n=12), ox))
        add(_box("EliteBootToe_%d" % s, (ox, -0.120, 0.060),
                 (0.145, 0.245, 0.100), mask, (0.0, 0.0, 0.0), 0.028, 2))
        add(_box("EliteBootToeCap_%d" % s, (ox, -0.208, 0.058),
                 (0.130, 0.085, 0.070), panel, (0.0, 0.0, 0.0), 0.022, 2))
        add(_box("EliteBootHeel_%d" % s, (ox, 0.052, 0.075),
                 (0.132, 0.130, 0.135), mask, (0.0, 0.0, 0.0), 0.022, 2))
        add(_box("EliteBootSole_%d" % s, (ox, -0.062, 0.014),
                 (0.150, 0.365, 0.028), mask, (0.0, 0.0, 0.0), 0.008, 1))
        if sgn > 0:
            # 右腿外侧腿挂枪套 + 固定带 + 手枪握把
            add(_box("EliteHolsterBody", (ox + 0.052, -0.128, 0.730),
                     (0.070, 0.055, 0.175), mask, (0.0, 0.0, 0.0), 0.016, 2))
            add(_box("EliteHolsterPistolGrip", (ox + 0.056, -0.145, 0.820),
                     (0.036, 0.040, 0.072), panel, (-12.0, 0.0, 0.0), 0.012, 2))
            add(_box("EliteHolsterStrapA", (ox + 0.010, -0.004, 0.825),
                     (0.228, 0.226, 0.024), cloth, (0.0, 0.0, 0.0), 0.006, 1))
            add(_box("EliteHolsterStrapB", (ox + 0.010, -0.004, 0.660),
                     (0.220, 0.218, 0.024), cloth, (0.0, 0.0, 0.0), 0.006, 1))

    # ---------- 拟真头部：枯瘦苍白人皮脸 + 7 只红瞳眼睛 + 露龈尖牙（保留恐怖面部） ----------
    if "skin" not in m:
        m.update(build_materials())
    for obj in R.build_boss_face(m):
        add(obj)

    # ---------- 尖冠：五片折面刃 + 双后掠角（头部保留） ----------
    crown_center = [(-0.040, 1.840), (0.040, 1.840), (0.032, 2.020), (0.000, 2.200), (-0.032, 2.020)]
    add(F._panel_xz("EliteCrownCenter", crown_center, lambda x: -0.028, 0.062, metal))
    for sgn in (-1.0, 1.0):
        s = int(sgn)
        c_in = [(sgn * 0.054, 1.845), (sgn * 0.115, 1.820), (sgn * 0.148, 1.960),
                (sgn * 0.162, 2.105), (sgn * 0.096, 1.975)]
        c_out = [(sgn * 0.118, 1.790), (sgn * 0.172, 1.745), (sgn * 0.226, 1.845),
                 (sgn * 0.242, 1.950), (sgn * 0.162, 1.862)]
        add(F._panel_xz("EliteCrownInner_%d" % s, c_in, lambda x: -0.022, 0.056, metal))
        add(F._panel_xz("EliteCrownOuter_%d" % s, c_out, lambda x: 0.018, 0.048, plate))
        add(F._flat_tube("EliteCrownSweep_%d" % s,
                         [(sgn * 0.060, 0.100, 1.820), (sgn * 0.092, 0.190, 1.920),
                          (sgn * 0.100, 0.268, 1.958), (sgn * 0.082, 0.330, 1.925)],
                         0.036, plate, sides=4, end_radius=0.003))
        add(_box("EliteCrownGem_%d" % s, (sgn * 0.085, -0.086, 1.835),
                 (0.022, 0.026, 0.050), accent, (0.0, sgn * 12.0, 0.0), 0.0008, 1))
    return parts


def build_elite_arms(m):
    """写实重装袖管与护臂：无尖刺、无腕刃、无发光件。"""
    cloth, plate, panel, metal, accent, glove = (
        m["cloth"], m["plate"], m["panel"], m["metal"], m["accent"], m["glove"])
    upper = []
    upper.append(_loft("EliteUpperArmCloth", [
        {"t": -0.50, "u": 0.096, "v": 0.098, "w": 0.096, "sq": 0.30},
        {"t": -0.30, "u": 0.098, "v": 0.100, "w": 0.096, "sq": 0.30},
        {"t": 0.00, "u": 0.088, "v": 0.090, "w": 0.086, "sq": 0.28},
        {"t": 0.30, "u": 0.078, "v": 0.080, "w": 0.078, "sq": 0.26},
        {"t": 0.50, "u": 0.075, "v": 0.077, "w": 0.075, "sq": 0.25},
    ], cloth, n=10))
    upper.append(_box("EliteUpperArmBand", (0.0, 0.0, 0.10),
                      (0.168, 0.170, 0.070), panel, (0.0, 0.0, 0.0), 0.014, 2))
    upper.append(_box("EliteUpperArmPocket", (0.072, 0.012, -0.08),
                      (0.020, 0.085, 0.105), cloth, (0.0, 0.0, 0.0), 0.008, 2))
    upper.append(_box("EliteElbowPad", (0.0, 0.012, 0.455),
                      (0.150, 0.160, 0.112), panel, (0.0, 0.0, 0.0), 0.026, 2))

    fore = []
    fore.append(_loft("EliteForeArmCloth", [
        {"t": -0.50, "u": 0.086, "v": 0.088, "w": 0.084, "sq": 0.28},
        {"t": -0.20, "u": 0.080, "v": 0.082, "w": 0.078, "sq": 0.28},
        {"t": 0.10, "u": 0.072, "v": 0.072, "w": 0.070, "sq": 0.26},
        {"t": 0.36, "u": 0.065, "v": 0.065, "w": 0.063, "sq": 0.25},
        {"t": 0.50, "u": 0.063, "v": 0.063, "w": 0.061, "sq": 0.25},
    ], cloth, n=10))
    fore.append(_box("EliteBracerShell", (0.0, -0.020, 0.050),
                     (0.132, 0.112, 0.350), plate, (0.0, 0.0, 0.0), 0.024, 2))
    fore.append(_box("EliteBracerPanel", (0.0, -0.090, 0.100),
                     (0.090, 0.042, 0.250), panel, (0.0, 0.0, 0.0), 0.014, 2))
    fore.append(_box("EliteWristCuff", (0.0, 0.0, 0.430),
                     (0.136, 0.136, 0.080), panel, (0.0, 0.0, 0.0), 0.018, 2))
    fore.append(_box("EliteWristStrap", (0.0, 0.0, 0.385),
                     (0.140, 0.140, 0.028), cloth, (0.0, 0.0, 0.0), 0.006, 1))
    return C.join_objects(upper, "BossUpperArm"), C.join_objects(fore, "BossForeArm")


def build_elite_gloves(m):
    """写实战术手套：去除指节尖刺与发光腕环。"""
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
    for tag, obj in [("EliteBoss", body), ("EliteUpperArm", upper_arm),
                     ("EliteForeArm", fore_arm)] + [("Elite" + g.name, g) for g in gloves]:
        obj.data.calc_loop_triangles()
        print("ELITE_BOSS %s tris=%d verts=%d" % (tag, len(obj.data.loop_triangles), len(obj.data.vertices)))
    out = os.path.join(args.out, "boss_body_elite.glb")
    C.export_glb(out)
    print("ELITE_BOSS exported %s" % out)


if __name__ == "__main__":
    main()