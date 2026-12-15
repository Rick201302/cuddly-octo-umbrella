# -*- coding: utf-8 -*-
"""终局 Boss「暗影小队指挥官」静态角色模型独立建模脚本。

用法（headless，不开 GUI）：
    blender.exe -b -P tools/blender/gen_shadow_boss.py

输出：assets/models/shadow_boss.glb

约定：单位米，Y 向上，面朝 +Z，双脚踩在 y=0；身高约 1.95m。
节点：Body / Head / Arm_L / Arm_R / Leg_L / Leg_R（静态网格，无骨骼）。
材质只用 gen_weapons.py 里约定的 10 个名字（只 import，不修改该文件）。
角色自身的左手边在 +X（面朝 +Z 时），所以 Arm_L / Leg_L 在 +X。
"""

import math
import os
import sys

import bpy
import bmesh
from mathutils import Vector

SCRIPT_DIR = os.path.dirname(os.path.abspath(__file__))
if SCRIPT_DIR not in sys.path:
    sys.path.insert(0, SCRIPT_DIR)

import gen_weapons as gw
from gen_weapons import Part, box, cyl, lathe, place, prism

PROJ_DIR = os.path.dirname(os.path.dirname(SCRIPT_DIR))
OUT_DIR = os.path.join(PROJ_DIR, "assets", "models")
OUT_PATH = os.path.join(OUT_DIR, "shadow_boss.glb")

HEIGHT = 1.955


# ================================================================ 几何小工具
def _loft(sections, n=16, cap=True):
    """沿 y 方向的椭圆截面放样。sections: [(y, cx, cz, rx, rz), ...]"""
    bm = bmesh.new()
    rings = []
    for (y, cx, cz, rx, rz) in sections:
        ring = []
        for i in range(n):
            a = 2.0 * math.pi * i / n
            ring.append(bm.verts.new((cx + rx * math.cos(a), y,
                                      cz + rz * math.sin(a))))
        rings.append(ring)
    for a, b in zip(rings[:-1], rings[1:]):
        for i in range(n):
            j = (i + 1) % n
            bm.faces.new((a[i], a[j], b[j], b[i]))
    if cap:
        bm.faces.new(rings[0])
        bm.faces.new(list(reversed(rings[-1])))
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    return bm


def _ellipsoid(center, radii, segs=16, rings=10):
    bm = bmesh.new()
    bmesh.ops.create_uvsphere(bm, u_segments=segs, v_segments=rings, radius=1.0)
    bmesh.ops.scale(bm, vec=Vector(radii), verts=bm.verts)
    bmesh.ops.translate(bm, vec=Vector(center), verts=bm.verts)
    return bm


def _band(center, r_in, r_out, y0, y1, a0, a1, n=12, sx=1.0, sz=1.0):
    """绕 y 轴的一段弧形厚板。角度从 +Z（正面）起算，朝 +X 为正。"""
    bm = bmesh.new()
    cx, _, cz = center
    ilo, ihi, olo, ohi = [], [], [], []
    for i in range(n + 1):
        a = math.radians(a0 + (a1 - a0) * i / n)
        ux, uz = math.sin(a) * sx, math.cos(a) * sz
        ilo.append(bm.verts.new((cx + r_in * ux, y0, cz + r_in * uz)))
        ihi.append(bm.verts.new((cx + r_in * ux, y1, cz + r_in * uz)))
        olo.append(bm.verts.new((cx + r_out * ux, y0, cz + r_out * uz)))
        ohi.append(bm.verts.new((cx + r_out * ux, y1, cz + r_out * uz)))
    for i in range(n):
        bm.faces.new((olo[i], olo[i + 1], ohi[i + 1], ohi[i]))
        bm.faces.new((ilo[i + 1], ilo[i], ihi[i], ihi[i + 1]))
        bm.faces.new((ihi[i], ohi[i], ohi[i + 1], ihi[i + 1]))
        bm.faces.new((olo[i], ilo[i], ilo[i + 1], olo[i + 1]))
    bm.faces.new((ilo[0], olo[0], ohi[0], ihi[0]))
    bm.faces.new((olo[n], ilo[n], ihi[n], ohi[n]))
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    return bm


def _ring_y(y0, y1, r_out, r_in, n=20, sx=1.0, sz=1.0, cx=0.0, cz=0.0):
    """整圈环带（可压成椭圆）。"""
    bm = lathe([(y0, r_out), (y1, r_out), (y1, r_in), (y0, r_in)], segs=n,
               axis="y", origin=(0.0, 0.0), closed=True)
    bmesh.ops.scale(bm, vec=Vector((sx, 1.0, sz)), verts=bm.verts)
    bmesh.ops.translate(bm, vec=Vector((cx, 0.0, cz)), verts=bm.verts)
    return bm


def _skirt(profile, n=20, sx=1.0, sz=1.0):
    bm = lathe(profile, segs=n, axis="y", origin=(0.0, 0.0), closed=True)
    bmesh.ops.scale(bm, vec=Vector((sx, 1.0, sz)), verts=bm.verts)
    return bm


def _ellipse_plate(a, b, ang_deg, y, size, bevel=0.008):
    """贴在椭圆下摆外沿的一块甲片。ang 从 +Z 起算，朝 +X 为正。"""
    t = math.radians(ang_deg)
    x, z = a * math.sin(t), b * math.cos(t)
    nx, nz = x / (a * a), z / (b * b)
    ry = math.degrees(math.atan2(nx, nz))
    bm = box((0.0, y, 0.0), size, bevel=bevel)
    place(bm, rot=(0.0, ry, 0.0), move=(x, 0.0, z))
    return bm


# ================================================================ Body
def _build_body():
    b = Part("Body")

    # ---- 躯干（夸张肩宽）
    b.add(_loft([(0.96, 0.0, 0.0, 0.235, 0.165),
                 (1.06, 0.0, 0.0, 0.225, 0.160),
                 (1.16, 0.0, 0.0, 0.240, 0.170),
                 (1.30, 0.0, 0.010, 0.290, 0.200),
                 (1.44, 0.0, 0.015, 0.320, 0.215),
                 (1.54, 0.0, 0.010, 0.320, 0.210),
                 (1.60, 0.0, 0.0, 0.280, 0.190),
                 (1.66, 0.0, -0.010, 0.170, 0.150)], n=20), "polymer")

    # ---- 胸甲（重型护甲板）
    b.add(prism([(-0.27, 1.50), (-0.30, 1.40), (-0.24, 1.24), (-0.10, 1.16),
                 (0.10, 1.16), (0.24, 1.24), (0.30, 1.40), (0.27, 1.50),
                 (0.12, 1.58), (-0.12, 1.58)],
                0.070, axis="z", at=0.205, bevel=0.012, segs=2), "steel_dark")
    b.add(prism([(-0.09, 1.47), (0.09, 1.47), (0.06, 1.22), (-0.06, 1.22)],
                0.030, axis="z", at=0.245, bevel=0.006, segs=2), "steel")
    # 胸口红色徽记
    b.add(prism([(0.0, 1.41), (0.048, 1.345), (0.0, 1.28), (-0.048, 1.345)],
                0.014, axis="z", at=0.262, bevel=0.003, segs=1), "accent")

    # ---- 背甲 + 背包
    b.add(prism([(-0.24, 1.52), (-0.28, 1.36), (-0.20, 1.20), (0.20, 1.20),
                 (0.28, 1.36), (0.24, 1.52)],
                0.060, axis="z", at=-0.190, bevel=0.010, segs=2), "steel_dark")
    b.add(box((0.0, 1.380, -0.255), (0.300, 0.260, 0.090), bevel=0.015),
          "steel_dark")
    b.add(box((0.0, 1.380, -0.305), (0.160, 0.180, 0.020), bevel=0.005), "steel")

    # ---- 腰带
    b.add(_ring_y(0.980, 1.070, 0.250, 0.200, n=20, sx=1.0, sz=0.74), "steel_dark")
    b.add(box((0.0, 1.025, 0.190), (0.090, 0.070, 0.030), bevel=0.008), "steel")

    # ---- 厚重下摆（锥形裙甲）+ 下摆甲片
    b.add(_skirt([(1.020, 0.235), (0.900, 0.275), (0.550, 0.330), (0.520, 0.300),
                  (0.900, 0.250), (1.020, 0.200)], n=20, sx=1.0, sz=0.80),
          "polymer")
    for k in range(6):
        ang = 30.0 + k * 60.0
        b.add(_ellipse_plate(0.325, 0.262, ang, 0.730, (0.170, 0.330, 0.034)),
              "steel_dark")
    # 下摆内侧暗面（挡住裙内空腔）
    b.add(lathe([(0.620, 0.290), (0.640, 0.0)], segs=20, axis="y",
                origin=(0.0, 0.0), closed=False, cap_start=True, cap_end=False),
          "port")

    # ---- 肩甲（夸张肩宽的主要来源）
    for s in (-1.0, 1.0):
        b.add(_ellipsoid((s * 0.340, 1.585, 0.0), (0.140, 0.105, 0.165), 18, 10),
              "steel_dark")
        b.add(_ellipsoid((s * 0.370, 1.500, 0.0), (0.120, 0.090, 0.150), 16, 8),
              "steel_dark")
        b.add(box((s * 0.430, 1.540, 0.0), (0.060, 0.190, 0.240), bevel=0.015),
              "steel")
        b.add(box((s * 0.340, 1.688, 0.0), (0.150, 0.020, 0.100), bevel=0.004),
              "accent")

    # ---- 披风：连接肩背的披肩 + 带撕裂缺口的下摆
    b.add(box((0.0, 1.600, -0.265), (0.620, 0.090, 0.170), bevel=0.015), "carbon")
    cape = [(-0.36, 1.62), (0.36, 1.62), (0.42, 1.10), (0.46, 0.62),
            (0.36, 0.48), (0.28, 0.60), (0.20, 0.42), (0.12, 0.56),
            (0.04, 0.40), (-0.06, 0.58), (-0.14, 0.44), (-0.22, 0.60),
            (-0.30, 0.46), (-0.40, 0.64), (-0.44, 1.10)]
    b.add(prism(cape, 0.024, axis="z", at=-0.340, bevel=0.003, segs=1,
                rot=(8.0, 0.0, 0.0), pivot=(0.0, 1.62, -0.340)), "carbon")
    # 披风上的撕裂口
    for (x, y, w, h) in ((-0.18, 1.05, 0.060, 0.170), (0.16, 0.86, 0.050, 0.150),
                         (0.02, 1.25, 0.045, 0.120)):
        bm = prism([(x, y + h * 0.5), (x + w * 0.5, y), (x, y - h * 0.5),
                    (x - w * 0.5, y)], 0.030, axis="z", at=-0.340, bevel=0.0,
                   rot=(8.0, 0.0, 0.0), pivot=(0.0, 1.62, -0.340))
        b.add(bm, "port")

    # ---- 围巾：颈部厚环 + 垂下的撕裂围巾尾
    b.add(_ring_y(1.580, 1.690, 0.215, 0.150, n=20, sx=1.0, sz=0.85, cz=-0.010),
          "carbon")
    tail = [(0.10, 1.60), (0.24, 1.60), (0.27, 1.20), (0.22, 1.02),
            (0.17, 1.14), (0.12, 0.98), (0.08, 1.16)]
    b.add(prism(tail, 0.030, axis="z", at=0.215, bevel=0.003, segs=1,
                rot=(-6.0, 0.0, 0.0), pivot=(0.0, 1.60, 0.215)), "carbon")

    return b


# ================================================================ Head
def _build_head():
    h = Part("Head")
    # 脖子
    h.add(cyl((0.0, 1.650, -0.010), 0.095, 0.120, axis="y", segs=16), "polymer")
    # 全罩头盔
    h.add(_loft([(1.660, 0.0, 0.0, 0.105, 0.115),
                 (1.700, 0.0, 0.005, 0.135, 0.150),
                 (1.780, 0.0, 0.010, 0.150, 0.168),
                 (1.860, 0.0, 0.010, 0.145, 0.160),
                 (1.910, 0.0, 0.005, 0.115, 0.125),
                 (1.935, 0.0, 0.0, 0.060, 0.065)], n=18), "steel_dark")
    # 无面部细节的面罩
    h.add(_loft([(1.700, 0.0, 0.060, 0.105, 0.115),
                 (1.800, 0.0, 0.075, 0.115, 0.125),
                 (1.880, 0.0, 0.060, 0.095, 0.105)], n=14), "polymer")
    # 红色目镜（accent）
    h.add(_band((0.0, 0.0, 0.010), 0.130, 0.186, 1.785, 1.850, -68.0, 68.0,
                n=12), "accent")
    # 目镜上下边框
    h.add(_band((0.0, 0.0, 0.010), 0.125, 0.192, 1.755, 1.790, -72.0, 72.0,
                n=12), "steel")
    h.add(_band((0.0, 0.0, 0.010), 0.125, 0.192, 1.845, 1.880, -72.0, 72.0,
                n=12), "steel")
    # 耳侧护甲
    for s in (-1.0, 1.0):
        h.add(cyl((s * 0.152, 1.780, 0.0), 0.045, 0.030, axis="x", segs=14),
              "steel")
    # 头盔顶脊
    h.add(prism([(-0.10, 1.900), (-0.03, 1.930), (0.10, 1.945), (0.16, 1.955),
                 (0.02, 1.955), (-0.10, 1.930)],
                0.032, axis="x", bevel=0.004, segs=1), "steel_dark")
    # 后颈护板
    h.add(_band((0.0, 0.0, 0.0), 0.120, 0.165, 1.640, 1.720, 120.0, 240.0,
                n=10), "steel_dark")
    return h


# ================================================================ 手臂
def _build_arm(sign):
    p = Part("Arm_L" if sign > 0 else "Arm_R")
    sx = sign
    p.add(_loft([(1.580, sx * 0.330, 0.0, 0.085, 0.090),
                 (1.460, sx * 0.355, 0.0, 0.090, 0.095),
                 (1.320, sx * 0.378, 0.010, 0.082, 0.088),
                 (1.220, sx * 0.390, 0.020, 0.072, 0.078)], n=14), "polymer")
    p.add(_loft([(1.240, sx * 0.390, 0.020, 0.070, 0.075),
                 (1.100, sx * 0.395, 0.045, 0.075, 0.080),
                 (0.980, sx * 0.395, 0.065, 0.062, 0.066),
                 (0.930, sx * 0.395, 0.070, 0.052, 0.056)], n=14), "polymer")
    # 护臂
    p.add(box((sx * 0.400, 1.100, 0.085), (0.110, 0.190, 0.050), bevel=0.012),
          "steel_dark")
    # 肘甲
    p.add(_ellipsoid((sx * 0.390, 1.230, -0.020), (0.080, 0.070, 0.080), 14, 8),
          "steel_dark")
    # 手套
    p.add(_ellipsoid((sx * 0.395, 0.865, 0.075), (0.062, 0.075, 0.070), 14, 8),
          "rubber")
    return p


# ================================================================ 腿
def _build_leg(sign):
    p = Part("Leg_L" if sign > 0 else "Leg_R")
    sx = sign
    p.add(_loft([(1.020, sx * 0.130, 0.0, 0.115, 0.125),
                 (0.860, sx * 0.140, 0.0, 0.110, 0.120),
                 (0.660, sx * 0.145, 0.005, 0.095, 0.105),
                 (0.540, sx * 0.148, 0.010, 0.085, 0.095),
                 (0.400, sx * 0.150, 0.0, 0.082, 0.092),
                 (0.200, sx * 0.150, -0.005, 0.070, 0.078),
                 (0.120, sx * 0.150, -0.005, 0.066, 0.072)], n=16), "polymer")
    # 护膝
    p.add(_ellipsoid((sx * 0.148, 0.545, 0.075), (0.090, 0.105, 0.070), 14, 8),
          "steel_dark")
    # 胫甲
    p.add(box((sx * 0.150, 0.330, 0.070), (0.120, 0.260, 0.050), bevel=0.012),
          "steel_dark")
    # 靴子（鞋底踩在 y=0）
    p.add(box((sx * 0.150, 0.055, 0.020), (0.150, 0.110, 0.230), bevel=0.018),
          "rubber")
    p.add(box((sx * 0.150, 0.110, -0.010), (0.140, 0.100, 0.150), bevel=0.015),
          "rubber")
    return p


def _red_accent():
    """把 accent 材质的底色改成红色（材质名不变，仍是 accent）。"""
    mat = gw.get_mat("accent")
    bsdf = mat.node_tree.nodes.get("Principled BSDF")
    if bsdf is not None:
        bsdf.inputs["Base Color"].default_value = (0.62, 0.04, 0.03, 1.0)
        bsdf.inputs["Metallic"].default_value = 0.2
        bsdf.inputs["Roughness"].default_value = 0.25


def build():
    _red_accent()
    parts = [_build_body(), _build_head(), _build_arm(1.0), _build_arm(-1.0),
             _build_leg(1.0), _build_leg(-1.0)]
    return parts


# ================================================================ 导出 + 统计
def _verify(path):
    bpy.ops.wm.read_factory_settings(use_empty=True)
    bpy.ops.import_scene.gltf(filepath=path)
    total = 0
    names = []
    ymin, ymax = 1e9, -1e9
    for obj in sorted(bpy.data.objects, key=lambda o: o.name):
        names.append(obj.name)
        if obj.type == "MESH":
            obj.data.calc_loop_triangles()
            n = len(obj.data.loop_triangles)
            total += n
            mats = [m.name for m in obj.data.materials if m is not None]
            print("POST node=%s type=MESH tris=%d mats=%s" % (obj.name, n, mats))
            for v in obj.data.vertices:
                w = obj.matrix_world @ v.co
                ymin = min(ymin, w.y)
                ymax = max(ymax, w.y)
        else:
            print("POST node=%s type=%s" % (obj.name, obj.type))
    print("POST-EXPORT shadow_boss nodes=%s" % (",".join(names),))
    print("POST-EXPORT shadow_boss tris=%d bytes=%d ymin=%.4f ymax=%.4f"
          % (total, os.path.getsize(path), ymin, ymax))
    print("TRI-CHECK shadow_boss %s (%d <= 30000)"
          % ("PASS" if total <= 30000 else "FAIL", total))


def main():
    bpy.ops.wm.read_factory_settings(use_empty=True)
    gw._MATS.clear()
    parts = build()
    total = sum(p.tris() for p in parts)
    print("PRE-EXPORT shadow_boss tris=%d parts=%d" % (total, len(parts)))
    for p in parts:
        print("PRE node=%s tris=%d mats=%s" % (p.name, p.tris(), p.mat_names))
    print("TRI-CHECK(pre) shadow_boss %s (%d <= 30000)"
          % ("PASS" if total <= 30000 else "FAIL", total))
    os.makedirs(OUT_DIR, exist_ok=True)
    gw.export_parts("shadow_boss", parts, [], OUT_PATH)
    _verify(OUT_PATH)


if __name__ == "__main__":
    main()
