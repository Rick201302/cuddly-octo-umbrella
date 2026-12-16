# -*- coding: utf-8 -*-
"""ASH-12（12.7x55mm 大口径突击步枪）独立建模脚本 —— 恐怖血纹版。

用法（headless，不开 GUI）：
    blender.exe -b -P tools/blender/gen_ash12.py

输出：assets/weapons/ash12.glb

坐标与约定沿用 tools/blender/gen_weapons.py（只 import，不修改）：
x 右、y 上、z 朝后，枪口朝 -z，单位米；原点在握把顶端与机匣底面的交点。

这一版改了三件事：

1) 瞄具高度对齐游戏（修"红点卡枪里面"）
   游戏里微型红点的光轴固定在离枪身原点 82mm（Optics.sight_height_of），
   红点底座落在 46~58mm，导轨夹块从 28mm 起。上一版机匣顶面做到 135mm，
   红点整只埋在机匣实体里。现在机匣顶面收到 40mm、导轨顶 47mm ——
   和游戏里其它步枪同一套高度，红点正好骑在导轨上。

2) 皮肤换成恐怖血纹
   主体材质改成 skin_blood：游戏侧 weapon_glb.gd 的皮肤着色器新增 pattern 3
   （暗红枪铁 + 大片血斑 + 溅射血点 + 往下流的血挂）。导轨/机件用 steel，
   弹孔用 port，握把垫用 rubber，铆钉用 brass。

3) 更凶的外形
   机匣切角成块面、护木加宽到 72mm、制退器加大成方块消焰器（前框 +
   两侧各三道排气槽 + 顶部散热鳍）、枪托钢管骨架换成"骨头"下撑。

导出节点：
    Base / Mag_standard / Muzzle_default / Stock_fixed / Grip_default
    Anchor_Muzzle / Anchor_GripRear / Anchor_GripFront / Anchor_Optic（空物体）
"""

import math
import os
import sys

import bpy
from mathutils import Vector

SCRIPT_DIR = os.path.dirname(os.path.abspath(__file__))
if SCRIPT_DIR not in sys.path:
    sys.path.insert(0, SCRIPT_DIR)

import gen_weapons as gw
from gen_weapons import (Anchor, Part, add_pin, add_pistol_grip, add_rail,
                         add_screw, add_trigger_group, box, cyl, lathe,
                         mag_stick, place, prism, rounded_rect, tube)

PROJ_DIR = os.path.dirname(os.path.dirname(SCRIPT_DIR))
OUT_PATH = os.path.join(PROJ_DIR, "assets", "weapons", "ash12.glb")

# ================================================================ 尺寸常量
# 全部是最终坐标（导出前不再整体缩放），单位米。
BY = 0.024                  # 枪管轴线高度
REC_HW = 0.038              # 机匣半宽（宽 76mm，12.7 口径的粗壮机匣）
REC_Y0 = 0.000              # 机匣底面（= 原点高度）
REC_Y1 = 0.040              # 机匣顶面（= 导轨基座高度，与游戏其它步枪同高）
REC_Z0 = -0.250             # 机匣前端
REC_Z1 = 0.150              # 机匣后端
RAIL_Z0, RAIL_Z1 = -0.170, 0.050
HG_Z0, HG_Z1 = -0.420, -0.245   # 护木（后端埋进机匣 5mm）
HG_Y0, HG_Y1 = -0.020, 0.040
HG_HW = 0.036               # 护木半宽（宽 72mm）
BARREL_R = 0.0145
BARREL_Z0 = -0.238          # 枪管后端埋进机匣
BARREL_Z1 = -0.450          # 枪管前端
BRAKE_Z0 = -0.436           # 制退器后端（与枪管重叠 14mm）
BRAKE_Z1 = -0.600           # 制退器前端 = 枪口
BORE_R = 0.0115
MAG_Z = -0.140
MAGW_Z0, MAGW_Z1 = -0.185, -0.095
MAGW_Y0 = -0.030            # 弹匣井底面
GRIP_ANGLE = 16.0
GRIP_SIZE = (0.042, 0.105, 0.056)
GRIP_REACH = 0.010
FORE_Z = -0.340             # 前握把位置
STOCK_Z1 = 0.392            # 托板前缘
BUTT_Z = 0.400              # 托垫后缘

# 材质：主体走游戏皮肤（skin_blood），细节用约定内的标准材质
M_BODY = "skin_blood"       # 血纹主体
M_STEEL = "steel"           # 导轨、机件
M_DARK = "steel_dark"       # 暗钢件
M_PORT = "port"             # 弹孔、凹槽
M_RUBBER = "rubber"         # 握把垫、托垫
M_BRASS = "brass"           # 铆钉

_gax = Vector((0.0, math.cos(math.radians(GRIP_ANGLE)),
               -math.sin(math.radians(GRIP_ANGLE))))
GRIP_TOP = Vector((0.0, 0.004, 0.0))
GRIP_POS = tuple(GRIP_TOP - _gax * (GRIP_SIZE[1] * 0.5 + GRIP_REACH))


# ================================================================ 小工具
def _strut(p0, p1, r, segs=14):
    """两点之间的圆钢管（只用于 x=0 平面内的杆件）。"""
    p0 = Vector(p0)
    p1 = Vector(p1)
    d = p1 - p0
    bm = cyl((0.0, 0.0, 0.0), r, d.length, axis="z", segs=segs,
             bevel=min(0.0012, r * 0.3))
    ang = math.degrees(math.atan2(-d.y, d.z))
    place(bm, rot=(ang, 0.0, 0.0), move=tuple((p0 + p1) * 0.5))
    return bm


def _knob(center, r, length, mat, segs=14):
    """骨头节：一个两端收圆鼓起的短柱（沿 z）。"""
    cx, cy, cz = center
    h = length * 0.5
    prof = [(cz - h, 0.0), (cz - h + length * 0.18, r * 0.72),
            (cz - h + length * 0.36, r), (cz + h - length * 0.36, r),
            (cz + h - length * 0.18, r * 0.72), (cz + h, 0.0)]
    return lathe(prof, segs=segs, axis="z", origin=(cx, cy))


def _blood_material():
    """皮肤材质：名字决定游戏侧用哪套着色器，底色只是没有着色器时的兜底。"""
    if "skin_blood" in gw._MATS:
        return gw._MATS["skin_blood"]
    mat = bpy.data.materials.new(name="skin_blood")
    mat.use_nodes = True
    bsdf = mat.node_tree.nodes.get("Principled BSDF")
    if bsdf:
        bsdf.inputs["Base Color"].default_value = (0.105, 0.013, 0.011, 1.0)
        bsdf.inputs["Metallic"].default_value = 0.45
        bsdf.inputs["Roughness"].default_value = 0.40
    gw._MATS["skin_blood"] = mat
    return mat


# ================================================================ Base
def _build_base():
    b = Part("Base")

    # ---- 机匣：切角块面（前上/后上各切一刀，比圆角盒更凶）
    b.add(prism([(REC_Z0, REC_Y0), (REC_Z0, 0.030),
                 (REC_Z0 + 0.022, REC_Y1), (REC_Z1 - 0.028, REC_Y1),
                 (REC_Z1, 0.030), (REC_Z1, REC_Y0)],
                REC_HW * 2.0, axis="x", bevel=0.004, segs=2), M_BODY)

    # ---- 两侧装甲板：外凸 4mm 的斜边板，侧面留一道凸脊
    for s in (-1.0, 1.0):
        b.add(prism([(REC_Z0 + 0.010, REC_Y0), (REC_Z0 + 0.018, 0.028),
                     (REC_Z1 - 0.014, 0.034), (REC_Z1, 0.012),
                     (REC_Z1, REC_Y0)],
                    0.0060, axis="x", at=s * (REC_HW + 0.0010),
                    bevel=0.0010, segs=1), M_BODY)
        b.add(box((s * (REC_HW + 0.0042), 0.016, -0.060), (0.0030, 0.014, 0.240),
                  bevel=0.0008, segs=1), M_STEEL)
        # 侧面的固定螺钉
        for i in range(3):
            add_screw(b, (s * (REC_HW + 0.0030), 0.026, -0.190 + i * 0.150),
                      axis="x", r=0.0042, h=0.004)

    # ---- 抛壳窗（右侧）+ 上下唇
    b.add(box((REC_HW + 0.0050, 0.024, -0.098), (0.0024, 0.014, 0.072),
              bevel=0.0006, segs=1), M_PORT)
    b.add(box((REC_HW + 0.0052, 0.032, -0.098), (0.0034, 0.0040, 0.076),
              bevel=0.0005, segs=1), M_STEEL)
    b.add(box((REC_HW + 0.0052, 0.016, -0.098), (0.0034, 0.0036, 0.076),
              bevel=0.0005, segs=1), M_STEEL)

    # ---- 拉机柄：带滚花握把的大拉机柄（12.7 后坐大，拉机柄要粗）
    b.add(cyl((REC_HW + 0.0130, 0.024, -0.030), 0.0078, 0.024, axis="x",
              segs=16), M_STEEL)
    b.add(cyl((REC_HW + 0.0240, 0.024, -0.030), 0.0092, 0.016, axis="x",
              segs=16), M_DARK)
    b.add(tube((REC_HW + 0.0180, 0.024, -0.030), 0.0105, 0.0078, 0.006,
               axis="x", segs=16, bevel=0.0006), M_STEEL)

    # ---- 机匣盖（后段，导轨让开）
    b.add(box((0.0, REC_Y1 + 0.0035, 0.100), (0.052, 0.009, 0.096), bevel=0.002),
          M_BODY)

    # ---- 机匣上方短导轨（红点骑在这上面）
    add_rail(b, RAIL_Z0, RAIL_Z1, REC_Y1, mat=M_STEEL)

    # ---- 枪管 + 加强套 + 枪口内孔。12.7 的枪管外径做到 29mm，
    # 再从护木孔里露出来，口径感靠"管粗"而不是靠贴图。
    b.add(cyl((0.0, BY, (BARREL_Z0 + BARREL_Z1) * 0.5), BARREL_R,
              BARREL_Z0 - BARREL_Z1, axis="z", segs=24, bevel=0.001), M_STEEL)
    # 枪管根部的粗加强套 + 两道散热环
    b.add(tube((0.0, BY, -0.268), 0.0225, BARREL_R, 0.040, axis="z", segs=20,
               bevel=0.001), M_DARK)
    for i in range(2):
        b.add(tube((0.0, BY, -0.284 - 0.014 * i), 0.0242, BARREL_R, 0.005,
                   axis="z", segs=20, bevel=0.0006), M_STEEL)
    b.add(cyl((0.0, BY, BARREL_Z1 - 0.0006), 0.0090, 0.002, axis="z", segs=20,
              bevel=0.0), M_PORT)
    # 弹匣井前沿的抛壳挡板 + 机匣前端的三角压筋（12.7 机匣的抗后坐结构）
    b.add(box((0.0, 0.024, REC_Z0 + 0.010), (0.058, 0.036, 0.012), bevel=0.003),
          M_STEEL)
    for s in (-1.0, 1.0):
        b.add(prism([(REC_Z0 + 0.020, REC_Y0 + 0.006), (REC_Z0 + 0.090, REC_Y0 + 0.006),
                     (REC_Z0 + 0.070, 0.032)], 0.0045, axis="x",
                    at=s * (REC_HW + 0.0044), bevel=0.0008, segs=1), M_DARK)

    # ---- 护木：72mm 宽，前端切角。散热槽改成真开孔（旧版只是贴在侧面的
    # 深色片，近景一看就是画上去的），孔里能看见下面的枪管。
    hg = Part("hg")
    hg.add(prism([(HG_Z0, -0.004), (HG_Z0 + 0.016, HG_Y0), (HG_Z1, HG_Y0),
                  (HG_Z1, HG_Y1), (HG_Z0 + 0.010, HG_Y1), (HG_Z0, 0.022)],
                 HG_HW * 2.0, axis="x", bevel=0.004, segs=2), M_BODY)
    hcav = Part("hcav")
    hcav.add(box((0.0, (HG_Y0 + HG_Y1) * 0.5 - 0.002, (HG_Z0 + HG_Z1) * 0.5),
                 (HG_HW * 2.0 - 0.022, HG_Y1 - HG_Y0 - 0.012,
                  HG_Z1 - HG_Z0 - 0.028), bevel=0.0), M_PORT)
    hg.cut(hcav, min_vol=0.2)
    hslots = Part("hslots")
    for s in (-1.0, 1.0):
        for i in range(5):
            hslots.add(box((s * (HG_HW - 0.004), BY, HG_Z0 + 0.044 + i * 0.032),
                           (0.016, 0.020, 0.022), bevel=0.0025, segs=1), M_PORT)
    # 护木顶部 4 个椭圆导气孔（12.7 的粗枪管需要向下排气，孔是真的通到底）
    for i in range(4):
        hslots.add(box((0.0, HG_Y1 - 0.005, HG_Z0 + 0.036 + i * 0.036),
                       (0.026, 0.014, 0.016), bevel=0.006, segs=1), M_PORT)
    hg.cut(hslots, min_vol=0.5)
    b.merge(hg)
    # 护木顶面的加强筋（不挡导轨，导轨在机匣上）
    b.add(box((0.0, HG_Y1 - 0.002, -0.330), (0.020, 0.006, 0.150), bevel=0.001),
          M_DARK)
    # 护木底部短导轨（前握把接口）
    b.add(box((0.0, HG_Y0 - 0.0035, FORE_Z), (0.026, 0.009, 0.110), bevel=0.0015),
          M_STEEL)

    # ---- 弹匣井：比普通弹匣更深更厚
    mid_z = (MAGW_Z0 + MAGW_Z1) * 0.5
    b.add(box((0.0, (MAGW_Y0 + 0.006) * 0.5, mid_z),
              (0.062, 0.006 - MAGW_Y0, MAGW_Z1 - MAGW_Z0), bevel=0.003), M_BODY)
    b.add(box((0.0, MAGW_Y0 + 0.006, mid_z),
              (0.070, 0.012, MAGW_Z1 - MAGW_Z0 + 0.008), bevel=0.003), M_DARK)
    # 弹匣释放钮
    b.add(box((0.0, -0.013, MAGW_Z1 + 0.005), (0.016, 0.013, 0.011), bevel=0.002),
          M_STEEL)
    # 弹匣井两侧的黄铜铆钉
    for s in (-1.0, 1.0):
        for i in range(2):
            b.add(cyl((s * 0.0362, MAGW_Y0 + 0.010, mid_z + (i * 2 - 1) * 0.030),
                      0.0042, 0.0040, axis="x", segs=10, bevel=0.0004), M_BRASS)

    # ---- 扳机护圈 + 扳机（扳机片与机匣之间补连接块，不悬空）
    add_trigger_group(b, -0.088, -0.006, REC_Y0, -0.045)
    b.add(box((0.0, -0.004, -0.066), (0.0064, 0.012, 0.010), bevel=0.001),
          M_DARK)

    # ---- 握把：12.7 口径的大握把
    add_pistol_grip(b, GRIP_POS, GRIP_SIZE, GRIP_ANGLE, mat=M_BODY,
                    reach=GRIP_REACH)
    add_pin(b, (0.0, 0.010, 0.058), r=0.0042, h=REC_HW * 2.0 + 0.004)

    return b


# ================================================================ 弹匣
def _build_mag():
    """10 发直弹匣：直插式，比普通弹匣更长更厚。"""
    p = Part("Mag_standard")
    top = (0.0, MAGW_Y0 + 0.016, MAG_Z)
    mag_stick(p, top, (0.048, 0.156, 0.094), 0.0, curve=0.0, insert=0.016,
              mat=M_BODY, plate_mat=M_DARK, ribs=4, rib_mat=M_DARK)
    for s in (-1.0, 1.0):
        # 侧面三道刻槽
        for i in range(3):
            p.add(box((s * 0.0250, -0.086, MAG_Z + (i - 1) * 0.030),
                      (0.0022, 0.104, 0.0085), bevel=0.0005, segs=1), M_PORT)
        # 两颗黄铜铆钉
        for i in range(2):
            p.add(cyl((s * 0.0250, -0.140, MAG_Z + (i * 2 - 1) * 0.028),
                      0.0042, 0.0030, axis="x", segs=10, bevel=0.0004), M_BRASS)
    # 12.7 直弹匣的辨识特征：前缘一列露头的大口径弹头 + 底部加固底板。
    # 单发弹头做小一点（16 段外圈 + 一道弹壳环），5 发一共才三百来面。
    for i in range(5):
        z = MAG_Z + 0.062 - 0.030 * i
        p.add(cyl((0.0, -0.030, z), 0.0132, 0.020, axis="z", segs=16, bevel=0.0008),
              M_BRASS)
        p.add(cyl((0.0, -0.030, z + 0.011), 0.0148, 0.006, axis="z", segs=16,
                  bevel=0.0006), M_DARK)
    p.add(box((0.0, -0.152, MAG_Z), (0.050, 0.010, 0.098), bevel=0.002), M_DARK)
    return p


# ================================================================ 枪口制退器
def _build_muzzle():
    """方块消焰器：壳体 + 前框 + 两侧各三道排气槽 + 顶部散热鳍。"""
    p = Part("Muzzle_default")
    length = BRAKE_Z0 - BRAKE_Z1
    z_mid = (BRAKE_Z0 + BRAKE_Z1) * 0.5

    # 壳体：大方块，比 7.62 的制退器粗一圈
    shell = Part("shell")
    shell.add(box((0.0, BY, z_mid), (0.072, 0.072, length), bevel=0.005, segs=1),
              M_BODY)
    # 侧向导气孔真开孔：每侧 3 个贯穿整个壳体的方孔（从孔里能看见贯穿内管），
    # 旧版是贴在外壳上的三道黑槽，12.7 的制退效果看不出来
    vc = Part("vc")
    for s in (-1.0, 1.0):
        for i in range(3):
            vc.add(box((s * 0.020, BY, BRAKE_Z0 - 0.032 - i * 0.044),
                       (0.052, 0.034, 0.024), bevel=0.0), M_PORT)
    shell.cut(vc, min_vol=0.55)
    p.merge(shell)
    # 前端加厚方框
    p.add(box((0.0, BY, BRAKE_Z1 + 0.009), (0.082, 0.082, 0.018), bevel=0.004,
              segs=1), M_BODY)
    # 枪口环 + 贯穿内管（内管做成实心钢筒，透过侧孔的影子才有厚度）
    p.add(tube((0.0, BY, BRAKE_Z1 + 0.004), 0.0235, BORE_R, 0.010, axis="z",
               segs=24, bevel=0.001), M_STEEL)
    p.add(lathe([(BRAKE_Z1 + 0.014, BORE_R), (BRAKE_Z1 + 0.014, 0.0165),
                 (BRAKE_Z0 - 0.002, 0.0165), (BRAKE_Z0 - 0.002, BORE_R)],
                segs=20, axis="z", origin=(0.0, BY), closed=True), M_PORT)
    # 顶部散热鳍：四道竖鳍
    for i in range(4):
        p.add(box((0.0, BY + 0.0400, BRAKE_Z0 - 0.040 - i * 0.038),
                  (0.046, 0.009, 0.012), bevel=0.0012, segs=1), M_DARK)
    # 前框上的四棱尖刺（哑光钢）
    for sx in (-1.0, 1.0):
        for sy in (-1.0, 1.0):
            p.add(box((sx * 0.0345, BY + sy * 0.0345, BRAKE_Z1 + 0.014),
                      (0.014, 0.014, 0.020), bevel=0.003, segs=1), M_STEEL)
    # 后箍（与枪管衔接）
    p.add(tube((0.0, BY, BRAKE_Z0 - 0.005), 0.0265, BORE_R, 0.014, axis="z",
               segs=24, bevel=0.001), M_STEEL)
    return p


# ================================================================ 骨架枪托
def _build_stock():
    """折叠式骨架枪托：钢管上梁 + 骨头下撑 + 托板。"""
    p = Part("Stock_fixed")
    # 铰接座：压进机匣尾端面 7mm
    p.add(box((0.0, 0.014, REC_Z1 + 0.006), (0.058, 0.058, 0.026), bevel=0.003),
          M_BODY)
    # 折叠铰链轴 + 轴头六角螺母 + 铰链锁扣（折叠托的机械关节）
    p.add(cyl((0.026, 0.014, REC_Z1 + 0.006), 0.0080, 0.056, axis="y", segs=14),
          M_STEEL)
    for s in (-1.0, 1.0):
        p.add(cyl((s * 0.0300, 0.014, REC_Z1 + 0.006), 0.0112, 0.0060,
                  axis="y", segs=6, bevel=0.0008), M_DARK)
        p.add(box((s * 0.0292, 0.014, REC_Z1 + 0.030), (0.0050, 0.014, 0.020),
                  bevel=0.0012, segs=1), M_STEEL)
        # 托骨的锁扣板（托折起来时扣在机匣侧面）
        p.add(box((s * 0.0292, -0.004, REC_Z1 - 0.010), (0.0050, 0.018, 0.012),
                  bevel=0.0012, segs=1), M_STEEL)
    # 上梁：钢管
    p.add(_strut((0.0, 0.030, REC_Z1 + 0.010), (0.0, 0.030, STOCK_Z1), 0.0098),
          M_STEEL)
    # 下梁：骨头（下撑是一根骨头，两端带关节鼓包）
    p.add(_strut((0.0, -0.010, REC_Z1 + 0.014), (0.0, -0.026, STOCK_Z1 - 0.006),
                 0.0080), M_BODY)
    p.add(_knob((0.0, -0.010, REC_Z1 + 0.014), 0.0155, 0.030, M_BODY), M_BODY)
    p.add(_knob((0.0, -0.026, STOCK_Z1 - 0.006), 0.0145, 0.028, M_BODY), M_BODY)
    # 中间立撑
    p.add(_strut((0.0, 0.030, 0.280), (0.0, -0.018, 0.280), 0.0078), M_STEEL)
    # 贴腮垫
    p.add(box((0.0, 0.042, 0.270), (0.030, 0.014, 0.116), bevel=0.003),
          M_RUBBER)
    # 托板 + 橡胶垫
    p.add(box((0.0, 0.008, STOCK_Z1 + 0.008), (0.052, 0.076, 0.016), bevel=0.003),
          M_BODY)
    p.add(box((0.0, 0.008, BUTT_Z), (0.048, 0.070, 0.010), bevel=0.003),
          M_RUBBER)
    return p


# ================================================================ 前握把
def _build_grip():
    p = Part("Grip_default")
    # 夹座：压进护木底面
    p.add(box((0.0, HG_Y0 - 0.0045, FORE_Z), (0.032, 0.017, 0.056), bevel=0.003),
          M_DARK)
    size = (0.036, 0.090, 0.040)
    reach = 0.010
    top_y = HG_Y0 + 0.004
    pos = (0.0, top_y - (size[1] * 0.5 + reach), FORE_Z)
    add_pistol_grip(p, pos, size, 0.0, mat=M_BODY, reach=reach)
    return p


def build():
    parts = [_build_base(), _build_mag(), _build_muzzle(), _build_stock(),
             _build_grip()]
    anchors = [
        Anchor("Anchor_Muzzle", (0.0, BY, BRAKE_Z1)),
        Anchor("Anchor_GripRear", (0.0, -0.041, 0.042)),
        Anchor("Anchor_GripFront", (0.0, -0.030, FORE_Z)),
        Anchor("Anchor_Optic", (0.0, REC_Y1 + 0.0072, -0.060)),
    ]
    return parts, anchors


# ================================================================ 导出 + 统计
def _verify(path):
    """导出后重新导入 GLB，逐节点统计三角面、材质名与包围盒。"""
    bpy.ops.wm.read_factory_settings(use_empty=True)
    bpy.ops.import_scene.gltf(filepath=path)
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
    print("POST-EXPORT ash12 nodes=%s" % (",".join(names),))
    print("POST-EXPORT ash12 tris=%d bytes=%d" % (total, os.path.getsize(path)))
    print("TRI-CHECK ash12 %s (%d <= 30000)" % ("PASS" if total <= 30000 else "FAIL",
                                                total))
    print("POST-BBOX gltf x=[%.4f,%.4f] y=[%.4f,%.4f] z=[%.4f,%.4f]"
          % (lo[0], hi[0], lo[1], hi[1], lo[2], hi[2]))


def main():
    bpy.ops.wm.read_factory_settings(use_empty=True)
    gw._MATS.clear()
    _blood_material()
    parts, anchors = build()
    total = sum(p.tris() for p in parts)
    print("PRE-EXPORT ash12 tris=%d parts=%d" % (total, len(parts)))
    for p in parts:
        print("PRE node=%s tris=%d mats=%s" % (p.name, p.tris(), p.mat_names))
    print("TRI-CHECK(pre) ash12 %s (%d <= 30000)"
          % ("PASS" if total <= 30000 else "FAIL", total))
    os.makedirs(os.path.dirname(OUT_PATH), exist_ok=True)
    gw.export_parts("ash12", parts, anchors, OUT_PATH)
    _verify(OUT_PATH)


if __name__ == "__main__":
    main()
