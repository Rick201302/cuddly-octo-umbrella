"""生涯第 60 章终局 Boss「终局指挥官」专属折面造型生成器。

设计要点：硬朗折面、尖冠、六眼红色发光缝、獠牙下颌滤罐、高立领、
不对称巨型尖刺肩甲与残破披风、脊柱刃；蒙皮到 7 骨 + 单位长度手臂/手甲供 IK 驱动。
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
    }
    return mats


def build_elite_body(m):
    cloth, plate, panel, metal, mask, accent = (
        m["cloth"], m["plate"], m["panel"], m["metal"], m["mask"], m["accent"])
    parts = []
    add = parts.append

    # ---------- 躯干底布（折面收腰，胸背加厚） ----------
    add(_loft("EliteTorsoCore", [
        {"t": 0.78, "u": 0.150, "v": 0.108, "w": 0.108, "sq": 0.5},
        {"t": 0.90, "u": 0.140, "v": 0.100, "w": 0.100, "sq": 0.5},
        {"t": 1.00, "u": 0.150, "v": 0.112, "w": 0.110, "sq": 0.55},
        {"t": 1.12, "u": 0.188, "v": 0.135, "w": 0.128, "sq": 0.6},
        {"t": 1.26, "u": 0.228, "v": 0.158, "w": 0.148, "sq": 0.65},
        {"t": 1.38, "u": 0.238, "v": 0.152, "w": 0.142, "sq": 0.65},
        {"t": 1.46, "u": 0.188, "v": 0.124, "w": 0.120, "sq": 0.55},
        {"t": 1.52, "u": 0.100, "v": 0.092, "w": 0.092, "sq": 0.35},
    ], cloth, n=10))

    # ---------- 胸甲：三层折面肋骨甲 + 中央胸骨刃 + 红色核心 ----------
    for sgn in (-1.0, 1.0):
        s = int(sgn)
        add(_box("EliteRibUpper_%d" % s, (sgn * 0.100, -0.158, 1.352),
                 (0.165, 0.078, 0.088), plate, (8.0, -sgn * 16.0, sgn * 16.0), 0.008, 1))
        add(_box("EliteRibMid_%d" % s, (sgn * 0.090, -0.165, 1.258),
                 (0.150, 0.072, 0.074), panel, (6.0, -sgn * 18.0, sgn * 14.0), 0.007, 1))
        add(_box("EliteRibLow_%d" % s, (sgn * 0.080, -0.156, 1.170),
                 (0.132, 0.066, 0.064), plate, (5.0, -sgn * 20.0, sgn * 10.0), 0.006, 1))
        add(_box("EliteClavicle_%d" % s, (sgn * 0.155, -0.100, 1.452),
                 (0.185, 0.095, 0.052), metal, (0.0, -sgn * 12.0, sgn * 22.0), 0.008, 1))
    sternum = [(-0.050, 1.455), (-0.085, 1.365), (-0.060, 1.272), (-0.028, 1.255),
               (-0.048, 1.150), (0.000, 1.070), (0.048, 1.150), (0.028, 1.255),
               (0.060, 1.272), (0.085, 1.365), (0.050, 1.455), (0.000, 1.490)]
    add(F._panel_xz("EliteSternumBlade", sternum, lambda x: -0.198 + abs(x) * 0.36, 0.030, metal))
    add(F._panel_xz("EliteSternumCoreFrame", [(-0.050, 1.345), (0.0, 1.372), (0.050, 1.345),
                                              (0.042, 1.245), (0.0, 1.200), (-0.042, 1.245)],
                    lambda x: -0.208 + abs(x) * 0.36, 0.018, panel))
    add(_box("EliteChestCore", (0.0, -0.214, 1.282), (0.056, 0.020, 0.056), accent,
             (0.0, 45.0, 0.0), 0.0008, 1))
    add(_box("EliteChestCoreSlitA", (0.0, -0.193, 1.185), (0.022, 0.026, 0.040), accent,
             (0.0, 45.0, 0.0), 0.0008, 1))
    add(_box("EliteChestCoreSlitB", (0.0, -0.188, 1.135), (0.016, 0.024, 0.028), accent,
             (0.0, 45.0, 0.0), 0.0008, 1))

    # ---------- 高立领（龙颚式环颈护甲，只围侧后颈） ----------
    add(_box("EliteCollarBack", (0.0, 0.118, 1.565), (0.280, 0.062, 0.220), plate, (0.0, 0.0, 0.0), 0.010, 1))
    for sgn in (-1.0, 1.0):
        s = int(sgn)
        add(_box("EliteCollarSide_%d" % s, (sgn * 0.132, 0.030, 1.545),
                 (0.072, 0.200, 0.235), plate, (0.0, sgn * 16.0, 0.0), 0.008, 1))
        add(_box("EliteCollarFang_%d" % s, (sgn * 0.168, -0.040, 1.595),
                 (0.046, 0.100, 0.270), metal, (0.0, sgn * 24.0, sgn * 8.0), 0.006, 1))
        add(F._flat_tube("EliteCollarHorn_%d" % s,
                         [(sgn * 0.118, 0.100, 1.660), (sgn * 0.145, 0.155, 1.790),
                          (sgn * 0.160, 0.215, 1.940)], 0.030, metal, sides=4, end_radius=0.002))

    # ---------- 不对称肩甲：+X 侧三根上挑冠刺，-X 侧巨型残刃 ----------
    for sgn in (-1.0, 1.0):
        s = int(sgn)
        add(_box("ElitePauldronTop_%d" % s, (sgn * 0.330, 0.000, 1.440),
                 (0.240, 0.270, 0.078), plate, (0.0, sgn * 20.0, 0.0), 0.010, 1))
        add(_box("ElitePauldronMid_%d" % s, (sgn * 0.402, 0.000, 1.385),
                 (0.205, 0.250, 0.068), panel, (0.0, sgn * 28.0, 0.0), 0.010, 1))
        add(_box("ElitePauldronLow_%d" % s, (sgn * 0.455, 0.000, 1.325),
                 (0.160, 0.210, 0.058), plate, (0.0, sgn * 34.0, 0.0), 0.008, 1))
        add(_box("ElitePauldronRim_%d" % s, (sgn * 0.305, -0.128, 1.450),
                 (0.230, 0.034, 0.052), metal, (0.0, sgn * 20.0, 0.0), 0.004, 1))
        add(_box("ElitePauldronRimB_%d" % s, (sgn * 0.305, 0.128, 1.450),
                 (0.230, 0.034, 0.052), metal, (0.0, sgn * 20.0, 0.0), 0.004, 1))
    # +X：三根上挑尖冠刺
    add(F._flat_tube("EliteShoulderHornA0",
                     [(0.300, 0.000, 1.440), (0.360, 0.010, 1.660), (0.390, 0.020, 1.950),
                      (0.360, 0.030, 2.140)], 0.046, metal, sides=4, end_radius=0.002))
    add(F._flat_tube("EliteShoulderHornB0",
                     [(0.400, 0.030, 1.430), (0.500, 0.040, 1.600), (0.580, 0.050, 1.820)],
                     0.034, metal, sides=4, end_radius=0.002))
    add(F._flat_tube("EliteShoulderHornC0",
                     [(0.440, -0.040, 1.395), (0.540, -0.060, 1.500), (0.610, -0.085, 1.630)],
                     0.027, metal, sides=4, end_radius=0.002))
    add(F._flat_tube("EliteShoulderHornD0",
                     [(0.370, -0.060, 1.420), (0.470, -0.100, 1.520), (0.540, -0.130, 1.680)],
                     0.026, metal, sides=4, end_radius=0.002))
    # -X：巨型折面残刃向下压出
    cleaver = [(-0.300, 1.465), (-0.500, 1.445), (-0.610, 1.350), (-0.670, 1.160),
               (-0.600, 0.980), (-0.560, 1.130), (-0.480, 1.230), (-0.360, 1.300)]
    add(F._panel_xz("ElitePauldronCleaver", cleaver, lambda x: -0.040, 0.078, metal))
    add(F._flat_tube("EliteShoulderHornB1",
                     [(-0.340, 0.000, 1.440), (-0.420, 0.020, 1.620), (-0.470, 0.030, 1.820)],
                     0.036, metal, sides=4, end_radius=0.002))
    add(F._flat_tube("EliteShoulderHornC1",
                     [(-0.400, -0.050, 1.410), (-0.490, -0.080, 1.520), (-0.560, -0.110, 1.650)],
                     0.028, metal, sides=4, end_radius=0.002))

    # ---------- 腰带与折面裙甲 ----------
    add(_loft("EliteBelt", [
        {"t": 0.945, "u": 0.172, "v": 0.128, "w": 0.124, "sq": 0.55},
        {"t": 1.035, "u": 0.168, "v": 0.124, "w": 0.120, "sq": 0.55},
    ], plate, n=8))
    add(_box("EliteBuckle", (0.0, -0.142, 0.992), (0.095, 0.036, 0.080), metal, (0.0, 0.0, 0.0), 0.006, 1))
    add(_box("EliteBuckleGem", (0.0, -0.162, 0.992), (0.036, 0.016, 0.036), accent, (0.0, 45.0, 0.0), 0.0008, 1))
    tasset = [(-0.085, 1.000), (0.085, 1.000), (0.076, 0.862), (0.000, 0.795), (-0.076, 0.862)]
    add(F._panel_xz("EliteTassetFront", tasset, lambda x: -0.148 + abs(x) * 0.12, 0.024, plate))
    for sgn in (-1.0, 1.0):
        s = int(sgn)
        add(_box("EliteTassetFrontSide_%d" % s, (sgn * 0.125, -0.112, 0.912),
                 (0.105, 0.052, 0.205), panel, (0.0, sgn * 6.0, -sgn * 28.0), 0.008, 1))
        add(_box("EliteTassetHip_%d" % s, (sgn * 0.196, 0.000, 0.900),
                 (0.056, 0.165, 0.215), plate, (0.0, sgn * 8.0, 0.0), 0.008, 1))
    add(_box("EliteTassetBack", (0.0, 0.138, 0.900), (0.185, 0.048, 0.205), panel, (0.0, 0.0, 0.0), 0.008, 1))

    # ---------- 双腿：加粗折面腿甲、尖膝、护胫 ----------
    for sgn in (-1.0, 1.0):
        s = int(sgn)
        ox = sgn * 0.155
        add(_shift(_loft("EliteThigh_%d" % s, [
            {"t": 0.96, "u": 0.108, "v": 0.112, "w": 0.108, "sq": 0.35},
            {"t": 0.86, "u": 0.108, "v": 0.110, "w": 0.106, "sq": 0.35},
            {"t": 0.72, "u": 0.098, "v": 0.100, "w": 0.096, "sq": 0.32},
            {"t": 0.58, "u": 0.086, "v": 0.088, "w": 0.086, "sq": 0.28},
            {"t": 0.50, "u": 0.080, "v": 0.082, "w": 0.080, "sq": 0.25},
        ], cloth, n=8), ox))
        add(_box("EliteThighPlate_%d" % s, (ox, -0.092, 0.750),
                 (0.158, 0.050, 0.330), plate, (0.0, 0.0, 0.0), 0.014, 1))
        add(_box("EliteThighRidge_%d" % s, (ox, -0.122, 0.760),
                 (0.070, 0.032, 0.270), metal, (0.0, 0.0, 0.0), 0.006, 1))
        add(_box("EliteKnee_%d" % s, (ox, -0.074, 0.470),
                 (0.148, 0.118, 0.128), metal, (0.0, 0.0, 0.0), 0.010, 1))
        add(F._flat_tube("EliteKneeSpike_%d" % s,
                         [(ox, -0.095, 0.475), (ox, -0.155, 0.520), (ox, -0.205, 0.585)],
                         0.038, metal, sides=4, end_radius=0.002))
        add(_shift(_loft("EliteShin_%d" % s, [
            {"t": 0.46, "u": 0.078, "v": 0.082, "w": 0.080, "sq": 0.30},
            {"t": 0.38, "u": 0.080, "v": 0.086, "w": 0.082, "sq": 0.30},
            {"t": 0.26, "u": 0.068, "v": 0.074, "w": 0.070, "sq": 0.28},
            {"t": 0.14, "u": 0.058, "v": 0.062, "w": 0.060, "sq": 0.25},
        ], cloth, n=8), ox))
        greave = [(ox - 0.070, 0.455), (ox + 0.070, 0.455), (ox + 0.076, 0.250),
                  (ox + 0.040, 0.135), (ox, 0.100), (ox - 0.040, 0.135), (ox - 0.076, 0.250)]
        add(F._panel_xz("EliteGreave_%d" % s, greave,
                        lambda x, ox=ox: -0.072 + abs(x - ox) * 0.28, 0.038, plate))
        add(_box("EliteShinRidge_%d" % s, (ox, -0.088, 0.300),
                 (0.036, 0.040, 0.270), metal, (0.0, 0.0, 0.0), 0.006, 1))
        collar = _loft("EliteBootCollar_%d" % s, [
            {"t": 0.150, "u": 0.072, "v": 0.076, "w": 0.076, "sq": 0.3},
            {"t": 0.100, "u": 0.078, "v": 0.084, "w": 0.082, "sq": 0.35},
            {"t": 0.060, "u": 0.080, "v": 0.086, "w": 0.084, "sq": 0.35},
        ], plate, n=8)
        add(_shift(collar, ox))
        toe_box = _box("EliteBootToe_%d" % s, (ox, -0.125, 0.052),
                       (0.135, 0.230, 0.095), metal, (0.0, 0.0, 0.0), 0.018, 1)
        add(toe_box)
        add(_box("EliteBootHeel_%d" % s, (ox, 0.048, 0.070),
                 (0.128, 0.140, 0.130), plate, (0.0, 0.0, 0.0), 0.014, 1))
        add(F._flat_tube("EliteBootSpike_%d" % s,
                         [(ox, -0.185, 0.075), (ox, -0.245, 0.085), (ox, -0.300, 0.110)],
                         0.032, metal, sides=4, end_radius=0.002))

    # ---------- 残破披风（挂在肩背后，下摆止于腰线以上） ----------
    cape_mid = [(-0.085, 1.470), (0.085, 1.470), (0.130, 1.110), (0.070, 1.005),
                (0.020, 1.065), (-0.030, 0.975), (-0.085, 1.035), (-0.140, 1.085)]
    add(F._panel_xz("EliteCapeMid", cape_mid, lambda x: 0.150 + abs(x) * 0.35, 0.018, cloth))
    for sgn in (-1.0, 1.0):
        s = int(sgn)
        cape_side = [(sgn * 0.090, 1.450), (sgn * 0.220, 1.430), (sgn * 0.340, 1.150),
                     (sgn * 0.300, 1.030), (sgn * 0.235, 1.095), (sgn * 0.180, 0.995),
                     (sgn * 0.125, 1.060), (sgn * 0.060, 1.025)]
        if sgn < 0:
            cape_side = list(reversed(cape_side))
        add(F._panel_xz("EliteCapeSide_%d" % s, cape_side,
                        lambda x: 0.150 + abs(x) * 0.30, 0.018, cloth))
    # 披风上的金属破口夹片
    for i, (cx, cz) in enumerate(((-0.240, 1.240), (0.250, 1.190), (0.075, 1.080), (-0.060, 1.200))):
        add(_box("EliteCapeClasp_%d" % i, (cx, 0.150 + abs(cx) * 0.31 + 0.020, cz),
                 (0.040, 0.020, 0.085), metal, (0.0, 18.0 * (1 if cx > 0 else -1), 0.0), 0.004, 1))

    # ---------- 背脊刃：5 片向后突出的折面骨鳍 ----------
    for i in range(5):
        z = 1.455 - i * 0.080
        w = 0.150 - i * 0.020
        fin = [(0.095, z + 0.055), (0.095 + w, z + 0.020), (0.075 + w, z - 0.052), (0.095, z - 0.050)]
        add(_panel_yz("EliteSpineFin_%d" % i, fin, lambda y: -0.022, 0.044, metal))
    add(_box("EliteSpineGlow", (0.0, 0.185, 1.245), (0.026, 0.060, 0.030), accent, (0.0, 0.0, 0.0), 0.0008, 1))

    # ---------- 头颈底 ----------
    add(_loft("EliteNeck", [
        {"t": 1.455, "u": 0.086, "v": 0.086, "w": 0.086, "sq": 0.4},
        {"t": 1.560, "u": 0.078, "v": 0.082, "w": 0.080, "sq": 0.4},
    ], mask, n=8))

    # ---------- 折面颅盔（高位尖颅） ----------
    add(_loft("EliteHelmet", [
        {"t": 1.515, "u": 0.082, "v": 0.104, "w": 0.096, "sq": 0.45},
        {"t": 1.560, "u": 0.108, "v": 0.136, "w": 0.116, "sq": 0.50},
        {"t": 1.630, "u": 0.124, "v": 0.152, "w": 0.130, "sq": 0.55},
        {"t": 1.700, "u": 0.128, "v": 0.154, "w": 0.132, "sq": 0.55},
        {"t": 1.780, "u": 0.114, "v": 0.132, "w": 0.120, "sq": 0.50},
        {"t": 1.850, "u": 0.076, "v": 0.088, "w": 0.088, "sq": 0.45},
        {"t": 1.895, "u": 0.030, "v": 0.034, "w": 0.034, "sq": 0.30},
    ], plate, n=10))

    # ---------- 骷髅面甲：眉骨、眼窝、六只红光眼、鼻脊、颊甲、獠牙口栅 ----------
    for sgn in (-1.0, 1.0):
        s = int(sgn)
        add(_box("EliteBrow_%d" % s, (sgn * 0.062, -0.150, 1.712),
                 (0.108, 0.060, 0.040), mask, (0.0, -sgn * 18.0, sgn * 10.0), 0.008, 1))
        add(_box("EliteEyeSocket_%d" % s, (sgn * 0.060, -0.148, 1.672),
                 (0.092, 0.040, 0.062), mask, (0.0, -sgn * 14.0, 0.0), 0.010, 1))
        add(F._beam("EliteEyeSlit_%d" % s,
                    (sgn * 0.024, -0.176, 1.660), (sgn * 0.096, -0.160, 1.684),
                    0.016, 0.014, accent))
        add(_box("EliteEyeSubA_%d" % s, (sgn * 0.088, -0.158, 1.640),
                 (0.032, 0.018, 0.012), accent, (0.0, -sgn * 22.0, 0.0), 0.0008, 1))
        add(_box("EliteEyeSubB_%d" % s, (sgn * 0.060, -0.166, 1.624),
                 (0.028, 0.018, 0.011), accent, (0.0, -sgn * 16.0, 0.0), 0.0008, 1))
        cheek = [(sgn * 0.046, 1.648), (sgn * 0.120, 1.668), (sgn * 0.128, 1.588),
                 (sgn * 0.088, 1.520), (sgn * 0.048, 1.556)]
        add(F._panel_xz("EliteCheekPlate_%d" % s, cheek,
                        lambda x: -0.172 + abs(x) * 0.34, 0.032, plate))
        add(_box("EliteTemplePlate_%d" % s, (sgn * 0.126, 0.000, 1.650),
                 (0.028, 0.130, 0.150), panel, (0.0, 0.0, sgn * 8.0), 0.006, 1))
        add(_box("EliteTempleGlow_%d" % s, (sgn * 0.141, -0.020, 1.650),
                 (0.012, 0.036, 0.060), accent, (0.0, 0.0, 0.0), 0.0008, 1))
        # 巨大的前伸獠牙滤罐/颚角
        add(F._flat_tube("EliteTusk_%d" % s,
                         [(sgn * 0.100, -0.060, 1.600), (sgn * 0.152, -0.130, 1.578),
                          (sgn * 0.170, -0.200, 1.525), (sgn * 0.150, -0.248, 1.452)],
                         0.040, metal, sides=6, end_radius=0.006))
        add(_box("EliteTuskCollar_%d" % s, (sgn * 0.108, -0.072, 1.600),
                 (0.060, 0.060, 0.072), panel, (0.0, sgn * 20.0, sgn * 18.0), 0.006, 1))
        add(_box("EliteTuskGlow_%d" % s, (sgn * 0.132, -0.112, 1.592),
                 (0.020, 0.030, 0.020), accent, (0.0, 0.0, 0.0), 0.0008, 1))
        # 下颌咬合齿
        add(F._flat_tube("EliteFangOuter_%d" % s,
                         [(sgn * 0.052, -0.160, 1.575), (sgn * 0.058, -0.178, 1.525),
                          (sgn * 0.046, -0.170, 1.478)], 0.011, metal, sides=4, end_radius=0.002))
        add(_box("EliteJawPlate_%d" % s, (sgn * 0.072, -0.120, 1.508),
                 (0.052, 0.062, 0.070), plate, (0.0, sgn * 6.0, sgn * 22.0), 0.006, 1))

    add(F._beam("EliteForeheadSlit", (0.0, -0.150, 1.730), (0.0, -0.138, 1.805),
                0.020, 0.016, accent))
    add(F._beam("EliteNoseRidge", (0.0, -0.160, 1.700), (0.0, -0.186, 1.588),
                0.034, 0.030, metal))
    add(F._beam("EliteNoseBridge", (0.0, -0.174, 1.610), (0.0, -0.166, 1.578),
                0.050, 0.022, plate))
    add(_box("EliteMawRecess", (0.0, -0.128, 1.535), (0.140, 0.070, 0.092), mask, (0.0, 0.0, 0.0), 0.012, 1))
    add(_box("EliteMawGrate", (0.0, -0.168, 1.532), (0.102, 0.020, 0.070), plate, (0.0, 0.0, 0.0), 0.004, 1))
    for i in range(5):
        x = (i - 2) * 0.026
        zb = 1.495 + (0.006 if i % 2 == 0 else 0.0)
        zt = 1.566 - (0.008 if i % 2 else 0.0)
        add(F._flat_tube("EliteMawTooth_%d" % i,
                         [(x, -0.170, zb), (x * 1.06, -0.184, (zb + zt) * 0.5),
                          (x * 1.14, -0.176, zt)], 0.009, metal, sides=4, end_radius=0.002))
    add(_box("EliteChinBlade", (0.0, -0.150, 1.468), (0.076, 0.062, 0.060), metal, (0.0, 0.0, 0.0), 0.010, 1))
    add(F._flat_tube("EliteChinSpike", [(0.0, -0.155, 1.462), (0.0, -0.200, 1.420),
                                        (0.0, -0.232, 1.365)], 0.024, metal, sides=4, end_radius=0.002))

    # ---------- 尖冠：五片折面刃 + 双后掠角 ----------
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
    cloth, plate, panel, metal, accent, glove = (
        m["cloth"], m["plate"], m["panel"], m["metal"], m["accent"], m["glove"])
    upper = []
    upper.append(_loft("EliteUpperArmCloth", [
        {"t": -0.50, "u": 0.090, "v": 0.092, "w": 0.090, "sq": 0.30},
        {"t": -0.30, "u": 0.092, "v": 0.094, "w": 0.090, "sq": 0.30},
        {"t": 0.00, "u": 0.082, "v": 0.084, "w": 0.080, "sq": 0.28},
        {"t": 0.30, "u": 0.072, "v": 0.074, "w": 0.072, "sq": 0.26},
        {"t": 0.50, "u": 0.070, "v": 0.072, "w": 0.070, "sq": 0.25},
    ], cloth, n=8))
    upper.append(_box("EliteUpperPauldronA", (0.0, 0.0, -0.36), (0.235, 0.235, 0.220), plate, (0.0, 0.0, 0.0), 0.018, 1))
    upper.append(_box("EliteUpperPauldronB", (0.0, -0.020, -0.21), (0.195, 0.205, 0.160), panel, (0.0, 0.0, 0.0), 0.014, 1))
    upper.append(_box("EliteUpperArmBand", (0.0, 0.0, 0.10), (0.175, 0.175, 0.090), plate, (0.0, 45.0, 0.0), 0.010, 1))
    upper.append(F._flat_tube("EliteUpperSpike", [(0.060, 0.040, -0.34), (0.140, 0.050, -0.22),
                                                  (0.200, 0.060, -0.04)], 0.034, metal, sides=4, end_radius=0.002))
    upper.append(_box("EliteElbowCap", (0.0, 0.0, 0.46), (0.168, 0.168, 0.125), metal, (0.0, 0.0, 0.0), 0.012, 1))
    upper.append(F._flat_tube("EliteElbowSpike", [(0.0, 0.045, 0.48), (0.0, 0.150, 0.55),
                                                  (0.0, 0.215, 0.635)], 0.034, metal, sides=4, end_radius=0.002))

    fore = []
    fore.append(_loft("EliteForeArmCloth", [
        {"t": -0.50, "u": 0.084, "v": 0.086, "w": 0.082, "sq": 0.28},
        {"t": -0.20, "u": 0.078, "v": 0.080, "w": 0.076, "sq": 0.28},
        {"t": 0.10, "u": 0.070, "v": 0.070, "w": 0.068, "sq": 0.26},
        {"t": 0.36, "u": 0.062, "v": 0.062, "w": 0.060, "sq": 0.25},
        {"t": 0.50, "u": 0.060, "v": 0.060, "w": 0.058, "sq": 0.25},
    ], cloth, n=8))
    fore.append(_box("EliteBracerA", (0.0, -0.020, 0.05), (0.140, 0.110, 0.420), plate, (0.0, 0.0, 0.0), 0.012, 1))
    fore.append(_box("EliteBracerB", (0.0, -0.080, 0.10), (0.100, 0.050, 0.300), panel, (0.0, 0.0, 0.0), 0.008, 1))
    fore.append(_box("EliteBracerRidge", (0.0, -0.108, 0.10), (0.036, 0.020, 0.260), metal, (0.0, 0.0, 0.0), 0.004, 1))
    fore.append(_box("EliteWristCuff", (0.0, 0.0, 0.43), (0.142, 0.142, 0.095), metal, (0.0, 0.0, 0.0), 0.010, 1))
    fore.append(F._flat_tube("EliteWristGlow", [(0.0, -0.072, 0.40), (0.0, -0.080, 0.46)],
                             0.018, accent, sides=4, end_radius=0.018))
    fin = [(0.020, -0.05), (0.140, 0.08), (0.205, 0.34), (0.070, 0.26), (0.000, 0.10)]
    fore.append(_panel_yz("EliteForeBlade", fin, lambda y: -0.020, 0.036, metal))
    return C.join_objects(upper, "BossUpperArm"), C.join_objects(fore, "BossForeArm")


def build_elite_gloves(m):
    glove, plate, metal, accent = m["glove"], m["plate"], m["metal"], m["accent"]
    out = []
    for hand in ("BossGloveR", "BossGloveL"):
        parts = []
        parts.append(_loft(hand + "_Palm", [
            {"t": -0.024, "u": 0.052, "v": 0.030, "w": 0.026, "sq": 0.55},
            {"t": 0.010, "u": 0.060, "v": 0.035, "w": 0.030, "sq": 0.55},
            {"t": 0.042, "u": 0.052, "v": 0.028, "w": 0.024, "sq": 0.45},
        ], plate, axis="Y", n=8))
        for i in range(4):
            fx = 0.036 - float(i) * 0.024
            parts.append(F._flat_tube(hand + "_Finger%d" % i,
                                      [(fx, 0.040, -0.002), (fx, 0.070, -0.014),
                                       (fx, 0.090, -0.036), (fx, 0.098, -0.058)],
                                      0.0115, glove, sides=5, end_radius=0.006))
            parts.append(F._flat_tube(hand + "_Knuckle%d" % i,
                                      [(fx, 0.030, 0.040), (fx, 0.022, 0.078), (fx, 0.014, 0.108)],
                                      0.012, metal, sides=4, end_radius=0.002))
        parts.append(F._flat_tube(hand + "_Thumb",
                                  [(0.042, -0.012, -0.002), (0.058, 0.004, -0.008),
                                   (0.062, 0.026, -0.016), (0.052, 0.040, -0.026)],
                                  0.0125, glove, sides=5, end_radius=0.006))
        parts.append(_box(hand + "_BackPlate", (0.0, 0.034, 0.030), (0.104, 0.024, 0.078), metal, (0.0, 0.0, 0.0), 0.006, 1))
        parts.append(_box(hand + "_Cuff", (0.0, -0.026, 0.030), (0.108, 0.028, 0.068), plate, (0.0, 0.0, 0.0), 0.008, 1))
        parts.append(_box(hand + "_CuffGlow", (0.0, -0.026, 0.068), (0.062, 0.014, 0.010), accent, (0.0, 0.0, 0.0), 0.0008, 1))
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