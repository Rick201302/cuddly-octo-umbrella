# -*- coding: utf-8 -*-
"""AA-12 全自动霰弹枪（20 发弹鼓）独立硬表面建模脚本。

用法（headless，不开 GUI）：
    blender.exe --background --python tools/blender/guns_aa12.py

输出：assets/weapons/aa12.glb

坐标与节点约定沿用 tools/blender/gen_weapons.py（只 import 复用，不修改本体）：
x 右、y 上、z 朝后，枪口朝 -z，单位米，原点在握把顶端与机匣底面的交点附近。

造型要点：
- 厚重长机匣（72mm 宽、侧面大块平面 + 倒角 + 两侧浅凹面板）+ 机匣顶盖 + 顶部皮卡汀尼轨；
- 粗枪管（42mm 级）+ 带双排散热凹槽的聚合物护木 + 原厂三室侧排制退器；
- 实心聚合物枪托（两侧三道防滑凹槽）+ 橡胶托垫/贴腮，宽体手枪握把；
- Mag_standard 为 20 发弹鼓：轴线沿枪管方向（z），从枪口方向看是一个圆盘；
  鼓身 + 环箍 + 前后端盖（压环 / 放射压筋 / 轮毂 / 轴帽 / 锁钉）+ 鼓顶供弹颈座；
- 沙漠黄战损涂装：机匣、顶盖、护木、握把、枪托、鼓身用 skin_desert 材质，
  运行时由 weapon_glb.gd 的皮肤着色器（pattern 4）统一上色；
- 瞄具不在这里建：GLB 枪的瞄具由 weapon_model.gd 按 Optics 数据统一装配，
  烘进 Base 会和运行时那只镜叠在一起挡住开镜视线；
- 配件锁死在 WeaponDefs.special_attachments()（mag=standard / muzzle=default /
  stock=fixed / grip=default），所以只导出这几样用得到的变体，面数预算全部留给枪身。
"""

import math
import os
import sys

import bmesh
import bpy
from mathutils import Vector

SCRIPT_DIR = os.path.dirname(os.path.abspath(__file__))
if SCRIPT_DIR not in sys.path:
    sys.path.insert(0, SCRIPT_DIR)

import gen_weapons as gw
from gen_weapons import (Anchor, Part, add_pistol_grip, add_rail, add_screw,
                         add_trigger_group, box, cyl, lathe, prism, tube)

PROJ_DIR = os.path.dirname(os.path.dirname(SCRIPT_DIR))
OUT_PATH = os.path.join(PROJ_DIR, "assets", "weapons", "aa12.glb")

# ================================================================ 尺寸常量
BY = 0.014              # 枪管轴线高度
MUZZLE_Z = -0.560       # 枪管末端
RAIL_Y = 0.058          # 机匣顶盖顶面 / 导轨底面高度
RAIL_TOP = RAIL_Y + 0.0072
OPTIC_Z = -0.030        # 瞄具安装点（导轨上）
DRUM_Z = -0.070         # 弹鼓前后中心（对准弹匣井）
DRUM_CY = -0.140        # 弹鼓圆心高度
DRUM_R = 0.072          # 弹鼓半径
DRUM_LEN = 0.076        # 弹鼓沿枪管方向的长度（12 号弹壳长度量级）
SKIN = "skin_desert"     # 沙漠黄战损涂装（运行时皮肤着色器 pattern 4）


# ================================================================ 20 发弹鼓
def _add_drum_aa12(m, top, radius=DRUM_R, length=DRUM_LEN, mat=SKIN,
                   plate_mat="steel_dark"):
    """20 发弹鼓：轴线沿枪管方向（z），从枪口方向看是一个完整的圆盘。

    组成：鼓身（倒角回转体）+ 环箍 + 前后端盖（外圈压环 / 放射压筋 /
    中心轮毂 / 黄铜轴帽 / 锁钉）+ 鼓顶供弹颈座（插进机匣弹匣井）。
    """
    cz = top[2]
    cy = DRUM_CY
    R = radius
    half = length * 0.5

    # 鼓身：倒角回转体（两端收小被端盖盖住）
    m.add(lathe([(cz - half + 0.001, R * 0.80), (cz - half + 0.003, R * 0.95),
                 (cz - half + 0.009, R), (cz + half - 0.009, R),
                 (cz + half - 0.003, R * 0.95), (cz + half - 0.001, R * 0.80)],
                segs=32, axis="z", origin=(0.0, cy), closed=False,
                cap_start=True, cap_end=True), mat)
    # 环箍（鼓身外圈加强带）
    m.add(tube((0.0, cy, cz), R + 0.0018, R - 0.0045, 0.024, axis="z", segs=32,
               bevel=0.001), "steel")

    # 前后端盖与装饰（s=-1 朝枪口，s=+1 朝枪托）
    for s in (-1.0, 1.0):
        # 端盖主盘
        m.add(cyl((0.0, cy, cz + s * (half + 0.0005)), R * 0.855, 0.006, axis="z",
                  segs=32, bevel=0.0018), plate_mat)
        # 外圈压环
        m.add(tube((0.0, cy, cz + s * (half + 0.0042)), R * 0.815, R * 0.700, 0.0035,
                   axis="z", segs=32, bevel=0.0008), "steel")
        # 中心凹盘 + 轮毂环 + 黄铜轴帽
        m.add(cyl((0.0, cy, cz + s * (half + 0.0048)), R * 0.360, 0.004, axis="z",
                  segs=20, bevel=0.0012), mat)
        m.add(tube((0.0, cy, cz + s * (half + 0.0070)), R * 0.235, R * 0.160, 0.003,
                   axis="z", segs=16, bevel=0.0006), "steel")
        m.add(cyl((0.0, cy, cz + s * (half + 0.0074)), R * 0.160, 0.003, axis="z",
                  segs=16, bevel=0.0009), "accent")
        # 横跨轮毂的卷簧钥匙条
        m.add(box((0.0, cy, cz + s * (half + 0.0092)), (R * 0.30, 0.0075, 0.0030),
                  bevel=0.0008, segs=1), "steel")
        # 六根放射压筋（位于中心凹盘与外圈压环之间）
        r_mid = R * 0.535
        for i in range(6):
            a = math.radians(60.0 * i)
            m.add(box((r_mid * math.cos(a), cy + r_mid * math.sin(a),
                       cz + s * (half + 0.0048)),
                      (R * 0.345, 0.0075, 0.0046), bevel=0.0012, segs=1,
                      rot=(0.0, 0.0, math.degrees(a))), "steel")
        # 压环外侧三颗小锁钉（避开压筋）
        for i in range(3):
            a = math.radians(60.0 * i + 30.0)
            rr = R * 0.758
            m.add(cyl((rr * math.cos(a), cy + rr * math.sin(a),
                       cz + s * (half + 0.0066)), 0.0032, 0.003, axis="z", segs=8,
                      bevel=0.0005), "steel_dark")

    # 鼓顶供弹颈座（插入机匣底部的弹匣井）
    m.add(box((0.0, -0.063, cz), (0.052, 0.036, 0.070), bevel=0.004, segs=2),
          "steel_dark")
    # 颈座与鼓身之间的肩部过渡（侧视梯形）
    m.add(prism([(cz + 0.036, cy + R - 0.024), (cz + 0.036, -0.050),
                 (cz + 0.028, -0.048), (cz - 0.028, -0.048),
                 (cz - 0.036, -0.050), (cz - 0.036, cy + R - 0.024)],
                0.050, axis="x", bevel=0.003, segs=1), "steel_dark")
    # 颈座两侧加强竖筋
    for s in (-1.0, 1.0):
        m.add(box((s * 0.0272, -0.064, cz), (0.0032, 0.026, 0.050), bevel=0.001,
                  segs=1), "steel")


def _add_default_grip(part, z, y_top):
    """原厂前握把（Grip_default）：短垂直握把 + 钢夹座。"""
    part.add(box((0.0, y_top - 0.004, z), (0.032, 0.012, 0.048), bevel=0.002,
                 segs=1), "steel_dark")
    for s in (-1.0, 1.0):
        add_screw(part, (s * 0.0165, y_top - 0.004, z), axis="x", r=0.0032, h=0.003)
    prof = [(0.019, -0.008), (0.021, -0.030), (0.018, -0.060), (0.020, -0.072),
            (-0.018, -0.072), (-0.020, -0.058), (-0.017, -0.026), (-0.020, -0.008)]
    part.add(prism([(z + dz, y_top + dy) for (dz, dy) in prof], 0.034, axis="x",
                   bevel=0.0045, segs=2), SKIN)
    for s in (-1.0, 1.0):
        part.add(box((s * 0.0172, y_top - 0.042, z), (0.0016, 0.044, 0.024),
                     bevel=0.0010, segs=1), "rubber")
        for i in range(3):
            part.add(box((s * 0.0182, y_top - 0.026 - 0.013 * i, z),
                         (0.0015, 0.0032, 0.022), bevel=0.0006, segs=1), "rubber")
    part.add(box((0.0, y_top - 0.074, z), (0.038, 0.006, 0.043), bevel=0.0015,
                 segs=1), "steel_dark")


# ================================================================ 原厂枪口（三室侧排制退器）
def _factory_brake(name):
    z0 = MUZZLE_Z
    p = Part(name)
    body = Part("body")
    body.add(lathe([(z0 - 0.064, 0.0112), (z0 - 0.064, 0.0250),
                    (z0 - 0.070, 0.0290), (z0 + 0.010, 0.0290),
                    (z0 + 0.016, 0.0260), (z0 + 0.016, 0.0112)],
                   segs=24, axis="z", origin=(0.0, BY), closed=True), "steel")
    cut = Part("cut")
    for i in range(3):
        z = z0 - 0.002 - 0.018 * i
        cut.add(box((0.0, BY, z), (0.072, 0.0125, 0.0105), bevel=0.0), "port")
    body.cut(cut, min_vol=0.35)
    p.merge(body)
    # 前端皇冠环 + 后端锁环（盖住与枪管的接缝）
    p.add(tube((0.0, BY, z0 - 0.0690), 0.0296, 0.0112, 0.006, axis="z", segs=24,
               bevel=0.0008), "steel_dark")
    p.add(tube((0.0, BY, z0 + 0.011), 0.0312, 0.0200, 0.012, axis="z", segs=24,
               bevel=0.0008), "steel_dark")
    return p, z0 - 0.072


# ================================================================ 实心固定托
def _solid_stock(name, prof, width=0.050):
    p = Part(name)
    body = Part("body")
    body.add(prism(prof, width, axis="x", bevel=0.005, segs=2), SKIN)
    # 两侧三道防滑凹槽（1.5mm 深），大块平面才有受光层次
    grooves = Part("grooves")
    for s in (-1.0, 1.0):
        for i in range(3):
            grooves.add(box((s * (width * 0.5), -0.020 + 0.018 * i, 0.285),
                            (0.0030, 0.008, 0.090), bevel=0.0012, segs=1), SKIN)
    body.cut(grooves, min_vol=0.8)
    p.merge(body)
    z_max = max(z for (z, _) in prof)
    y_lo = min(y for (_, y) in prof)
    y_hi = max(y for (_, y) in prof)
    # 橡胶托垫（包住后端）
    p.add(box((0.0, (y_lo + y_hi) * 0.5 - 0.002, z_max + 0.009),
              (width + 0.008, (y_hi - y_lo) + 0.004, 0.020), bevel=0.004,
              segs=2), "rubber")
    # 贴腮垫
    p.add(box((0.0, y_hi + 0.004, 0.288), (width * 0.86, 0.010, 0.118),
              bevel=0.003, segs=2), "rubber")
    # 托底钢质背板带（位于托垫前方）
    p.add(box((0.0, (y_lo + y_hi) * 0.5, z_max - 0.004),
              (width + 0.004, (y_hi - y_lo) * 0.86, 0.010), bevel=0.002,
              segs=1), "steel_dark")
    return p


# ================================================================ AA-12 主体
def build_aa12():
    parts = []
    anchors = []
    base = Part("Base")

    # ---- 厚重机匣：右侧抛壳窗真开孔 + 两侧浅凹面板
    recv = Part("recv")
    recv.add(prism([(0.172, 0.032), (0.164, 0.050), (-0.170, 0.050),
                    (-0.176, 0.044), (-0.176, -0.034), (-0.162, -0.050),
                    (0.160, -0.050), (0.172, -0.040)],
                   0.072, axis="x", bevel=0.004, segs=2), SKIN)
    cut = Part("cut")
    cut.add(box((0.036, 0.020, 0.012), (0.020, 0.022, 0.068), bevel=0.004, segs=2),
            "port")
    recv.cut(cut, min_vol=0.6)
    pockets = Part("pockets")
    for s in (-1.0, 1.0):
        pockets.add(box((s * 0.0362, -0.014, -0.075), (0.0030, 0.026, 0.150),
                        bevel=0.0012, segs=1), SKIN)
        pockets.add(box((s * 0.0362, 0.016, 0.125), (0.0030, 0.026, 0.070),
                        bevel=0.0012, segs=1), SKIN)
    recv.cut(pockets, min_vol=0.8)
    base.merge(recv)
    # 抛壳窗内：枪机 + 半露出的黄铜弹壳
    base.add(box((0.0275, 0.019, 0.022), (0.004, 0.014, 0.046), bevel=0.0012,
                 segs=1), "steel")
    base.add(cyl((0.0295, 0.0235, 0.038), 0.0052, 0.020, axis="x", segs=14,
                 bevel=0.0008), "brass")
    # 抛壳窗后方的黄铜导壳板（楔形）
    base.add(prism([(0.050, 0.008), (0.050, 0.032), (0.060, 0.032), (0.066, 0.020),
                    (0.060, 0.008)], 0.006, axis="x", at=0.0375, bevel=0.001,
                   segs=1), "steel_dark")
    # 弹匣井后方的弹匣释放拨片
    base.add(box((0.0, -0.060, -0.021), (0.030, 0.014, 0.010), bevel=0.002,
                 segs=1), "steel")

    # ---- 机匣顶盖 + 顶部皮卡汀尼导轨 + 顶盖后端锁扣
    base.add(prism([(-0.032, 0.050), (-0.029, 0.056), (-0.023, 0.058),
                    (0.023, 0.058), (0.029, 0.056), (0.032, 0.050)],
                   0.312, axis="z", at=0.0, bevel=0.0012, segs=1), SKIN)
    add_rail(base, -0.150, 0.150, RAIL_Y, mat="steel_dark")
    base.add(box((0.0, 0.0535, 0.158), (0.030, 0.008, 0.012), bevel=0.0015,
                 segs=1), "steel")
    # 顶盖两侧各一排散热槽（深色嵌条，略凸出斜面）
    for s in (-1.0, 1.0):
        for i in range(4):
            base.add(box((s * 0.0300, 0.0545, -0.110 + 0.040 * i),
                         (0.0020, 0.0030, 0.022), bevel=0.0), "port")

    # ---- 下机匣扳机座 + 弹匣井口 + 井口翻边 + 扳机组 + 手枪握把
    base.add(prism([(0.172, -0.048), (0.172, -0.056), (0.022, -0.056),
                    (0.006, -0.048)], 0.054, axis="x", bevel=0.002, segs=1),
             "steel_dark")
    base.add(prism([(-0.028, -0.048), (-0.028, -0.058), (-0.036, -0.064),
                    (-0.104, -0.064), (-0.112, -0.058), (-0.112, -0.048)],
                   0.058, axis="x", bevel=0.002, segs=1), SKIN)
    base.add(box((0.0, -0.066, -0.070), (0.064, 0.006, 0.092), bevel=0.002,
                 segs=1), "steel_dark")
    # 下机匣上沿的分界凸条
    base.add(box((0.0, -0.047, 0.095), (0.058, 0.004, 0.140), bevel=0.0012,
                 segs=1), "steel")
    add_trigger_group(base, 0.012, 0.092, -0.056, -0.092, mat="steel")
    add_pistol_grip(base, (0.0, -0.096, 0.126), (0.036, 0.100, 0.048), 16.0,
                    mat=SKIN, reach=0.012)
    # 左侧快慢机 + 指示刻线
    base.add(cyl((-0.0385, -0.024, 0.108), 0.0075, 0.006, axis="x", segs=16,
                 bevel=0.0008), "steel_dark")
    base.add(box((-0.0415, -0.030, 0.118), (0.0042, 0.009, 0.026), bevel=0.0012,
                 segs=1, rot=(-28.0, 0.0, 0.0)), "steel_dark")
    base.add(box((-0.0372, -0.016, 0.083), (0.0024, 0.003, 0.010), bevel=0.0005,
                 segs=1), "accent")
    # 右侧空仓挂机拨片
    base.add(box((0.0375, 0.000, 0.078), (0.0045, 0.018, 0.020), bevel=0.0015,
                 segs=1), "steel_dark")
    base.add(cyl((0.0382, 0.008, 0.070), 0.0030, 0.005, axis="x", segs=12,
                 bevel=0.0005), "steel")

    # ---- 左侧拉机柄与滑槽
    base.add(box((-0.0362, 0.024, -0.062), (0.0024, 0.0065, 0.090), bevel=0.001,
                 segs=1), "port")
    base.add(cyl((-0.042, 0.024, -0.098), 0.0085, 0.011, axis="x", segs=16,
                 bevel=0.001), "steel")
    base.add(cyl((-0.0485, 0.024, -0.098), 0.0105, 0.0045, axis="x", segs=16,
                 bevel=0.001), "steel_dark")

    # ---- 机匣两侧螺钉
    for s in (-1.0, 1.0):
        for z in (-0.138, 0.086, 0.142):
            for y in (0.034, -0.034):
                add_screw(base, (s * 0.0362, y, z), axis="x", r=0.0030, h=0.0022)

    # ---- 粗枪管（单件闭合回转体，带真实内膛）
    base.add(lathe([(-0.170, 0.0235), (-0.186, 0.0235), (-0.190, 0.0205),
                    (-0.342, 0.0205), (-0.346, 0.0228), (-0.360, 0.0228),
                    (-0.364, 0.0205), (-0.512, 0.0205), (-0.516, 0.0232),
                    (-0.544, 0.0232), (-0.552, 0.0212), (MUZZLE_Z, 0.0212),
                    (MUZZLE_Z, 0.0112), (-0.515, 0.0112)],
                   segs=24, axis="z", origin=(0.0, BY), closed=False,
                   cap_start=True, cap_end=True), "steel")
    # 护木前钢箍 + 枪管前段加强环
    base.add(tube((0.0, BY, -0.343), 0.0262, 0.0200, 0.014, axis="z", segs=24,
                  bevel=0.0008), "steel")
    base.add(tube((0.0, BY, -0.512), 0.0250, 0.0200, 0.008, axis="z", segs=24,
                  bevel=0.0008), "steel_dark")
    # 导气箍 + 导气管（护木前方的枪管上，导气管往后插进护木）
    base.add(box((0.0, BY + 0.004, -0.430), (0.048, 0.046, 0.030), bevel=0.003,
                 segs=1), "steel_dark")
    base.add(cyl((0.0, BY + 0.027, -0.385), 0.0060, 0.110, axis="z", segs=12,
                 bevel=0.0008), "steel")

    # ---- 护木（聚合物）：包住枪管根部，两侧双排真开散热凹槽
    hg = Part("hg")
    hg.add(prism([(-0.034, 0.024), (-0.026, 0.050), (0.026, 0.050),
                  (0.034, 0.024), (0.034, -0.010), (0.024, -0.032),
                  (-0.024, -0.032), (-0.034, -0.010)],
                 0.166, axis="z", at=-0.253, bevel=0.0035, segs=2), SKIN)
    slots = Part("slots")
    for z in (-0.208, -0.253, -0.298):
        for y in (0.022, 0.000):
            for s in (-1.0, 1.0):
                slots.add(box((s * 0.036, y, z), (0.018, 0.012, 0.032),
                              bevel=0.004, segs=2), "port")
    hg.cut(slots, min_vol=0.6)
    base.merge(hg)
    # 护木后端加强框（与机匣衔接处）+ 前端盖板
    base.add(box((0.0, 0.009, -0.171), (0.063, 0.080, 0.008), bevel=0.0025,
                 segs=1), "steel_dark")
    base.add(box((0.0, 0.009, -0.338), (0.070, 0.084, 0.006), bevel=0.002,
                 segs=1), "steel_dark")
    # 护木顶面一排散热槽（深色嵌条）
    for i in range(5):
        base.add(box((0.0, 0.0505, -0.195 - 0.028 * i), (0.030, 0.0016, 0.012),
                     bevel=0.0), "port")
    # 护木前后背带环
    base.add(tube((-0.0355, -0.002, -0.326), 0.0075, 0.0045, 0.0035, axis="x",
                  segs=14), "steel")

    # ---- 枪托连接座
    base.add(box((0.0, 0.006, 0.178), (0.058, 0.078, 0.028), bevel=0.003,
                 segs=2), "steel_dark")
    base.add(tube((-0.0265, -0.044, 0.342), 0.0075, 0.0045, 0.0035, axis="x",
                  segs=14), "steel")
    # 枪托连接座左侧的后背带环
    base.add(tube((-0.031, 0.020, 0.178), 0.0080, 0.0050, 0.0035, axis="x",
                  segs=14), "steel")
    parts.append(base)

    # ---- 弹匣：Mag_standard = 20 发弹鼓（配件锁死，只建这一种）
    m = Part("Mag_standard")
    _add_drum_aa12(m, (0.0, -0.040, DRUM_Z))
    parts.append(m)

    # ---- 枪口装置：原厂三室制退器（Muzzle_default + Muzzle_none）
    p, tip = _factory_brake("Muzzle_default")
    parts.append(p)
    anchors.append(Anchor("MuzzleTip_default", (0.0, BY, tip)))
    p, tip = _factory_brake("Muzzle_none")
    parts.append(p)
    anchors.append(Anchor("MuzzleTip_none", (0.0, BY, tip)))

    # ---- 枪托：实心托（Stock_fixed / Stock_standard）
    aa_stock = [(0.160, 0.042), (0.160, -0.040), (0.200, -0.048),
                (0.350, -0.062), (0.366, -0.054), (0.370, 0.028),
                (0.356, 0.048), (0.300, 0.054), (0.240, 0.050),
                (0.196, 0.044), (0.172, 0.042)]
    parts.append(_solid_stock("Stock_standard", aa_stock, 0.050))
    parts.append(_solid_stock("Stock_fixed", aa_stock, 0.050))

    # ---- 前握把：原厂 Grip_default
    gd = Part("Grip_default")
    _add_default_grip(gd, -0.285, -0.032)
    parts.append(gd)

    # ---- 锚点
    anchors.append(Anchor("Anchor_Muzzle", (0.0, BY, MUZZLE_Z - 0.072)))
    anchors.append(Anchor("Anchor_GripRear", (0.0, -0.096, 0.116)))
    anchors.append(Anchor("Anchor_GripFront", (0.0, -0.032, -0.285)))
    anchors.append(Anchor("Anchor_Optic", (0.0, RAIL_TOP, OPTIC_Z)))
    return parts, anchors


BUILDERS = {"aa12": build_aa12}


# ================================================================ 导出与自检
def _verify(path):
    total = 0
    names = []
    lo = [1e9] * 3
    hi = [-1e9] * 3
    for obj in sorted(bpy.data.objects, key=lambda o: o.name):
        names.append(obj.name)
        if obj.type == "MESH":
            obj.data.calc_loop_triangles()
            n = len(obj.data.loop_triangles)
            total += n
            for v in obj.data.vertices:
                w = obj.matrix_world @ v.co
                for k in range(3):
                    lo[k] = min(lo[k], w[k])
                    hi[k] = max(hi[k], w[k])
            mats = [m.name for m in obj.data.materials if m is not None]
            print("POST node=%s type=MESH tris=%d mats=%s" % (obj.name, n, mats))
        else:
            print("POST node=%s type=%s" % (obj.name, obj.type))
    print("POST-EXPORT aa12 nodes=%s" % (",".join(names),))
    print("POST-EXPORT aa12 tris=%d bytes=%d" % (total, os.path.getsize(path)))
    print("TRI-CHECK aa12 %s (%d <= 30000)" % ("PASS" if total <= 30000 else "FAIL",
                                               total))
    print("POST-BBOX gltf x=[%.4f,%.4f] y=[%.4f,%.4f] z=[%.4f,%.4f]"
          % (lo[0], hi[0], lo[1], hi[1], lo[2], hi[2]))


def main():
    argv = sys.argv
    ids = argv[argv.index("--") + 1:] if "--" in argv else ["aa12"]
    for wid in ids:
        if wid not in BUILDERS:
            print("UNKNOWN WEAPON", wid)
            continue
        bpy.ops.wm.read_factory_settings(use_empty=True)
        gw._MATS.clear()
        parts, anchors = BUILDERS[wid]()
        # 面加权法线：大平面（机匣侧面、枪托、鼓身）保持平整，只有倒角带渐变。
        # 不加的话，机匣侧面这种被倒角和布尔孔洞切过的大 n 边形会被顶点法线
        # 带出整片斜向的明暗褶皱（离线渲染里很明显）。导出时 export_apply 会应用它。
        for p in parts:
            wn = p.obj.modifiers.new("weighted_normal", "WEIGHTED_NORMAL")
            wn.mode = "FACE_AREA"
            wn.weight = 50
            wn.keep_sharp = True
        total = sum(p.tris() for p in parts)
        print("PRE-EXPORT %s tris=%d parts=%d" % (wid, total, len(parts)))
        for p in parts:
            print("PRE node=%s tris=%d mats=%s" % (p.name, p.tris(), p.mat_names))
        os.makedirs(os.path.dirname(OUT_PATH), exist_ok=True)
        gw.export_parts(wid, parts, anchors, OUT_PATH)
        _verify(OUT_PATH)


if __name__ == "__main__":
    main()
